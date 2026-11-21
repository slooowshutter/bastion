"use client";

import {
  useEffect,
  useId,
  useLayoutEffect,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent as ReactKeyboardEvent,
  type ReactNode,
  type Ref,
} from "react";

/*
 * Tool Access Map (clean style) – an agent in the middle with every tool of the run around it, flat on the page with hairline cards, in a single self-contained file.
 * A blue line runs to each tool the agent can reach, a gray dashed one to the rest; while a tool is being called a
 * deeper blue glint keeps running down its line. Every tool card says how it stands – how many calls, the last one's
 * time, Running, Failed, "Not used yet" or "No access". Tabs on top switch between the agents of the run; open a tool
 * for its calls, read input and output, and replay one on its own – with the same input or an edited one.
 * The styles are injected below, so no extra files are needed.
 */

export type ToolCallStatus = "running" | "done" | "failed";

export type ToolCall = {
  id: string;
  status: ToolCallStatus;
  /** What the agent sent – objects are shown as JSON and can be edited before a replay */
  input: unknown;
  /** What came back */
  output?: unknown;
  /** Why it failed */
  error?: string;
  /** When it was made, in ms from the start of the run – shown with formatTime */
  at?: number;
  /** How long it took, in ms */
  duration?: number;
  /** A call that was replayed by hand */
  replay?: boolean;
};

export type AccessTool = {
  id: string;
  name: string;
  /** A small mark, e.g. the product's logo */
  icon?: ReactNode;
  /** A few muted words next to the name in the calls view, e.g. "acme/web" */
  description?: string;
};

export type AgentTool = {
  /** The id of a tool in `tools` */
  id: string;
  /** Oldest first – a tool without calls shows as "Not used yet" */
  calls?: ToolCall[];
  /** Only needed when you don't pass `tools` */
  name?: string;
  icon?: ReactNode;
  description?: string;
};

export type MapAgentStatus = "queued" | "running" | "waiting" | "done" | "failed";

export type MapAgent = {
  id: string;
  name: string;
  /** Shown under the name, e.g. "GPT-6 Sol" */
  model?: string;
  /** A small mark in the tab and on the card, e.g. the model maker's logo */
  avatar?: ReactNode;
  /** A badge on the card – waiting reads "Needs you" */
  status: MapAgentStatus;
  /** What it works on */
  task?: string;
  /** Every tool it has access to – the rest of `tools` show as "No access" */
  tools: AgentTool[];
};

export type ToolAccessMapProps = {
  /** Pass them again whenever a call starts or comes back */
  agents: MapAgent[];
  /** Every tool of the run, in the order they're laid out – the first half on the left. Defaults to the tools of all agents together */
  tools?: AccessTool[];
  /** Controlled id of the agent on the map */
  agent?: string;
  /** The agent on the map at first (uncontrolled) – defaults to the first agent */
  defaultAgent?: string;
  /** A tab was picked */
  onAgentChange?: (id: string) => void;
  /** Replay was pressed – input is the call's own, or the one it was changed to (parsed from JSON when the original was an object) */
  onReplay?: (call: ToolCall, input: unknown, tool: AccessTool, agent: MapAgent) => void;
  /** Formats when a call was made – defaults to "0:42" */
  formatTime?: (ms: number) => string;
  /** Heading of the bar */
  title?: string;
  className?: string;
};

/* ---------- Formatting ---------- */

const cx = (...c: (string | false | undefined)[]) => c.filter(Boolean).join(" ");
const clock = (ms: number) => {
  const s = Math.max(0, Math.round(ms / 1000));
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};
const took = (ms?: number) => {
  if (ms === undefined || !Number.isFinite(ms)) return "";
  if (ms < 1000) return `${Math.round(ms)}ms`;
  const s = ms / 1000;
  if (s < 10) return `${s.toFixed(1)}s`;
  if (s < 60) return `${Math.round(s)}s`;
  return `${Math.floor(s / 60)}m ${Math.round(s % 60)}s`;
};
const isObject = (v: unknown) => typeof v === "object" && v !== null;
const pretty = (v: unknown) => {
  if (v === undefined) return "";
  if (typeof v === "string") return v;
  try {
    return JSON.stringify(v, null, 2);
  } catch {
    return String(v);
  }
};
// { branch: "pricing-page", from: "main" } → branch: "pricing-page", from: "main"
const brief = (v: unknown) => {
  if (!isObject(v) || Array.isArray(v)) return typeof v === "string" ? v : pretty(v);
  return Object.entries(v as Record<string, unknown>)
    .map(([k, x]) => `${k}: ${typeof x === "string" ? JSON.stringify(x) : isObject(x) ? JSON.stringify(x) : String(x)}`)
    .join(", ");
};

/* ---------- How each tool stands for the agent on the map ---------- */

type Slot = { tool: AccessTool; access: boolean; calls: ToolCall[]; last?: ToolCall };
const STATUS_WORD: Record<MapAgentStatus, string> = { queued: "Queued", running: "Running", waiting: "Needs you", done: "Done", failed: "Failed" };

/* ---------- Lines: measured in px so strokes, dashes and corners stay crisp ---------- */

const CARD_H = 46;
const GAP = 12;
const RADIUS = 10;

function Lines({ side, slots, agentKey, height }: { side: "left" | "right"; slots: Slot[]; agentKey: string; height: number }) {
  const ref = useRef<SVGSVGElement>(null);
  const [w, setW] = useState(0);
  useLayoutEffect(() => {
    const el = ref.current;
    if (!el) return;
    const measure = () => setW(el.getBoundingClientRect().width);
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  const cy = height / 2;
  const top = (height - (slots.length * (CARD_H + GAP) - GAP)) / 2;
  const bus = w / 2;
  // Every path runs from the agent to the tool, so the glint travels the same way on both sides
  const path = (i: number) => {
    const ty = top + i * (CARD_H + GAP) + CARD_H / 2;
    const ax = side === "left" ? w : 0;
    const tx = side === "left" ? 0 : w;
    const dir = side === "left" ? -1 : 1;
    if (Math.abs(ty - cy) < 1) return `M${ax} ${cy}H${tx}`;
    const r = Math.min(RADIUS, Math.abs(ty - cy) / 2, bus);
    const v = ty > cy ? 1 : -1;
    return `M${ax} ${cy}H${bus - dir * r}Q${bus} ${cy} ${bus} ${cy + v * r}V${ty - v * r}Q${bus} ${ty} ${bus + dir * r} ${ty}H${tx}`;
  };

  return (
    <svg ref={ref} className="ui-tamc__lines" data-side={side} width="100%" height={height} aria-hidden="true">
      {w > 0 && (
        <>
          {slots.map((s, i) => (
            <path key={`off-${s.tool.id}`} className="ui-tamc__line ui-tamc__line--off" d={path(i)} />
          ))}
          <g key={agentKey} className="ui-tamc__used">
            {slots.map((s, i) =>
              s.access ? <path key={`on-${s.tool.id}`} className="ui-tamc__line ui-tamc__line--on" d={path(i)} pathLength={100} style={{ "--i": i } as CSSProperties} /> : null,
            )}
          </g>
          {slots.map((s, i) =>
            s.last?.status === "running" && s.access ? <path key={`glint-${s.tool.id}`} className="ui-tamc__glint" d={path(i)} pathLength={100} /> : null,
          )}
          {slots.some((s) => s.access) && <circle className="ui-tamc__notch" cx={side === "left" ? w - 0.5 : 0.5} cy={cy} r="2.75" />}
        </>
      )}
    </svg>
  );
}

/* ---------- Component ---------- */

export function ToolAccessMap({
  agents,
  tools: toolsProp,
  agent: agentProp,
  defaultAgent,
  onAgentChange,
  onReplay,
  formatTime = clock,
  title = "Tool access",
  className,
}: ToolAccessMapProps) {
  const uid = useId();
  const [agentState, setAgentState] = useState(defaultAgent ?? agents[0]?.id);
  const agentId = agentProp ?? agentState;
  const current = agents.find((a) => a.id === agentId) ?? agents[0];
  const pick = (id: string) => {
    if (agentProp === undefined) setAgentState(id);
    onAgentChange?.(id);
  };

  // Every tool of the run – passed in, or gathered from the agents in the order they first appear
  const tools: AccessTool[] =
    toolsProp ??
    agents
      .flatMap((a) => a.tools)
      .filter((t, i, all) => all.findIndex((x) => x.id === t.id) === i)
      .map((t) => ({ id: t.id, name: t.name ?? t.id, icon: t.icon, description: t.description }));

  const slots: Slot[] = tools.map((tool) => {
    const own = current?.tools.find((t) => t.id === tool.id);
    const calls = own?.calls ?? [];
    return { tool, access: !!own, calls, last: calls[calls.length - 1] };
  });
  const half = Math.ceil(slots.length / 2);
  const left = slots.slice(0, half);
  const right = slots.slice(half);
  const rows = Math.max(left.length, right.length, 2);
  const mapH = rows * (CARD_H + GAP) - GAP;

  const reach = slots.filter((s) => s.access).length;
  const callCount = slots.reduce((n, s) => n + s.calls.length, 0);
  const running = slots.reduce((n, s) => n + s.calls.filter((c) => c.status === "running").length, 0);
  // The running tag keeps its last number while it fades out
  const [runningShown, setRunningShown] = useState(running);
  if (running > 0 && running !== runningShown) setRunningShown(running);

  /* The calls view */
  const [openTool, setOpenTool] = useState<string | null>(null);
  const openSlot = openTool ? slots.find((s) => s.tool.id === openTool && s.access) : undefined;
  const toolRefs = useRef(new Map<string, HTMLButtonElement>());
  const returnTo = useRef<string | null>(null);
  const viewRef = useRef<HTMLDivElement>(null);

  // A different agent closes the calls view
  const [prevAgent, setPrevAgent] = useState(current?.id);
  if (current?.id !== prevAgent) {
    setPrevAgent(current?.id);
    setOpenTool(null);
  }

  const back = () => {
    returnTo.current = openTool;
    setOpenTool(null);
  };
  useEffect(() => {
    if (openTool || !returnTo.current) return;
    toolRefs.current.get(returnTo.current)?.focus();
    returnTo.current = null;
  }, [openTool]);

  /* The stage grows to fit whatever is taller – the map or the calls */
  const stageRef = useRef<HTMLDivElement>(null);
  const [stageH, setStageH] = useState<number>();
  useLayoutEffect(() => {
    const el = stageRef.current;
    if (!el) return;
    const measure = () => setStageH(Math.max(...Array.from(el.children).map((c) => (c as HTMLElement).offsetHeight)));
    measure();
    const ro = new ResizeObserver(measure);
    Array.from(el.children).forEach((c) => ro.observe(c));
    return () => ro.disconnect();
  }, [openTool, current?.id]);

  /* Tabs: arrows move between agents and pick them */
  const tabRefs = useRef(new Map<string, HTMLButtonElement>());
  const onTabKey = (e: ReactKeyboardEvent, i: number) => {
    const n = agents.length;
    const keys: Record<string, number> = { ArrowRight: (i + 1) % n, ArrowLeft: (i - 1 + n) % n, Home: 0, End: n - 1 };
    if (!(e.key in keys)) return;
    e.preventDefault();
    const rtl = getComputedStyle(e.currentTarget).direction === "rtl";
    const next = rtl && (e.key === "ArrowRight" || e.key === "ArrowLeft") ? keys[e.key === "ArrowRight" ? "ArrowLeft" : "ArrowRight"] : keys[e.key];
    const a = agents[next];
    pick(a.id);
    tabRefs.current.get(a.id)?.focus();
  };

  const panelId = `ui-tamc-panel${uid}`;
  const tabId = (id: string) => `ui-tamc-tab${uid}-${id}`;

  const toolLabel = (s: Slot) => {
    if (!s.access) return `${s.tool.name}, no access`;
    const n = s.calls.length;
    const state = s.last?.status === "running" ? "running" : s.last?.status === "failed" ? "failed" : n > 0 ? "used" : "not used yet";
    return `${s.tool.name}, ${state}, ${n} ${n === 1 ? "call" : "calls"} – open its calls`;
  };

  const card = (s: Slot) => (
    <button
      key={s.tool.id}
      ref={(el) => {
        if (el) toolRefs.current.set(s.tool.id, el);
        else toolRefs.current.delete(s.tool.id);
      }}
      type="button"
      className="ui-tamc__tool"
      data-access={s.access || undefined}
      data-status={s.last?.status}
      disabled={!s.access}
      aria-label={toolLabel(s)}
      onClick={() => setOpenTool(s.tool.id)}
    >
      <span className="ui-tamc__tile">{s.tool.icon ?? <ToolGlyph />}</span>
      <span className="ui-tamc__tool-text">
        <span className="ui-tamc__tool-name" dir="auto">
          {s.tool.name}
        </span>
        <span className="ui-tamc__tool-state">
          {!s.access ? (
            "No access"
          ) : s.last?.status === "running" ? (
            <span className="ui-tamc__badge" data-tone="blue">
              Running
            </span>
          ) : s.last?.status === "failed" ? (
            <span className="ui-tamc__badge" data-tone="red">
              Failed
            </span>
          ) : s.last ? (
            `Last call ${took(s.last.duration)}`
          ) : (
            "Not used yet"
          )}
        </span>
      </span>
      {s.access && s.calls.length > 0 && <span className="ui-tamc__times">{s.calls.length}×</span>}
    </button>
  );

  return (
    <section className={cx("ui-tamc", className)} aria-label={title}>
      <style href="ui-tool-access-map-clean" precedence="default">
        {css}
      </style>

      <header className="ui-tamc__bar">
        <MapIcon />
        <h3 className="ui-tamc__title">{title}</h3>
        <div className="ui-tamc__counts" aria-live="polite" aria-atomic="true">
          <span className="ui-tamc__running" data-on={running > 0 || undefined} aria-hidden={running === 0 || undefined}>
            <Spinner />
            {runningShown} running
          </span>
          <span className="ui-tamc__count" style={{ minWidth: `${String(tools.length).length * 2 + 7}ch` }}>
            {reach}/{tools.length} tools
          </span>
          <span className="ui-tamc__count" style={{ minWidth: `${String(callCount).length + 7}ch` }}>
            · {callCount} {callCount === 1 ? "call" : "calls"}
          </span>
        </div>
      </header>

      <div className="ui-tamc__body">
        <div className="ui-tamc__tabs" role="tablist" aria-label="Agents">
          {agents.map((a, i) => (
            <button
              key={a.id}
              ref={(el) => {
                if (el) tabRefs.current.set(a.id, el);
                else tabRefs.current.delete(a.id);
              }}
              id={tabId(a.id)}
              type="button"
              role="tab"
              className="ui-tamc__tab"
              aria-selected={a.id === current?.id}
              aria-controls={panelId}
              tabIndex={a.id === current?.id ? 0 : -1}
              onClick={() => pick(a.id)}
              onKeyDown={(e) => onTabKey(e, i)}
            >
              <span className="ui-tamc__tab-mark">{a.avatar ?? <AgentGlyph />}</span>
              <span dir="auto">{a.name}</span>
            </button>
          ))}
        </div>

        <div
          id={panelId}
          role="tabpanel"
          aria-labelledby={current ? tabId(current.id) : undefined}
          aria-label={current ? `Tools of ${current.name}` : undefined}
          className="ui-tamc__panel"
          style={stageH ? { height: stageH } : undefined}
        >
          <div ref={stageRef} className="ui-tamc__stage">
            <div className="ui-tamc__map" inert={!!openSlot} data-hidden={openSlot ? true : undefined} style={{ "--map-h": `${mapH}px` } as CSSProperties}>
              <div className="ui-tamc__col" data-side="left">
                {left.map(card)}
              </div>
              <Lines side="left" slots={left} agentKey={current?.id ?? ""} height={mapH} />
              {current && (
                <div className="ui-tamc__agent" data-status={current.status}>
                  <div key={current.id} className="ui-tamc__agent-in">
                    <div className="ui-tamc__agent-head">
                      <span className="ui-tamc__tile ui-tamc__tile--agent">{current.avatar ?? <AgentGlyph />}</span>
                      <span className="ui-tamc__agent-id">
                        <span className="ui-tamc__agent-name" dir="auto">
                          {current.name}
                        </span>
                        {current.model && (
                          <span className="ui-tamc__agent-model" dir="auto">
                            {current.model}
                          </span>
                        )}
                      </span>
                      <span className="ui-tamc__badge ui-tamc__status" data-tone={current.status}>
                        {current.status === "running" && <Spinner />}
                        {STATUS_WORD[current.status]}
                      </span>
                    </div>
                    {current.task && (
                      <p className="ui-tamc__task" dir="auto">
                        {current.task}
                      </p>
                    )}
                  </div>
                </div>
              )}
              <Lines side="right" slots={right} agentKey={current?.id ?? ""} height={mapH} />
              <div className="ui-tamc__col" data-side="right">
                {right.map(card)}
              </div>
            </div>

            {openSlot && current && (
              <CallsView
                key={`${current.id}:${openSlot.tool.id}`}
                ref={viewRef}
                slot={openSlot}
                agent={current}
                formatTime={formatTime}
                onBack={back}
                onReplay={onReplay}
              />
            )}
          </div>
        </div>
      </div>
    </section>
  );
}

/* ---------- The calls of one tool ---------- */

function CallsView({
  slot,
  agent,
  formatTime,
  onBack,
  onReplay,
  ref,
}: {
  slot: Slot;
  agent: MapAgent;
  formatTime: (ms: number) => string;
  onBack: () => void;
  onReplay?: ToolAccessMapProps["onReplay"];
  ref?: Ref<HTMLDivElement>;
}) {
  const uid = useId();
  const calls = [...slot.calls].reverse(); // newest first
  const [selected, setSelected] = useState(calls[0]?.id);
  const call = calls.find((c) => c.id === selected) ?? calls[0];
  const [editing, setEditing] = useState(false);
  const [draft, setDraft] = useState("");
  const [problem, setProblem] = useState("");
  const listRef = useRef<HTMLDivElement>(null);
  const viewRef = useRef<HTMLDivElement>(null);
  const itemRefs = useRef(new Map<string, HTMLButtonElement>());

  // A new call (e.g. the replay) comes in on top and is shown
  const [count, setCount] = useState(calls.length);
  if (calls.length !== count) {
    setCount(calls.length);
    if (calls.length > count) setSelected(calls[0]?.id);
  }

  // Opening moves focus into the calls
  useEffect(() => {
    // Only when the view opens – the newest call, or the back button when there are none
    const first = listRef.current?.querySelector<HTMLElement>('[aria-selected="true"]');
    (first ?? viewRef.current?.querySelector<HTMLElement>("button"))?.focus();
  }, []);

  const show = (id: string) => {
    setSelected(id);
    setEditing(false);
    setProblem("");
  };

  const onListKey = (e: ReactKeyboardEvent) => {
    const i = calls.findIndex((c) => c.id === call?.id);
    const keys: Record<string, number> = { ArrowDown: Math.min(calls.length - 1, i + 1), ArrowUp: Math.max(0, i - 1), Home: 0, End: calls.length - 1 };
    if (!(e.key in keys)) return;
    e.preventDefault();
    const next = calls[keys[e.key]];
    if (!next) return;
    show(next.id);
    itemRefs.current.get(next.id)?.focus();
  };

  const run = () => {
    if (!call) return;
    let input: unknown = draft;
    if (isObject(call.input)) {
      try {
        input = JSON.parse(draft);
      } catch (err) {
        setProblem(`That isn't valid JSON – ${(err as Error).message}`);
        return;
      }
    }
    setEditing(false);
    setProblem("");
    onReplay?.(call, input, slot.tool, agent);
  };

  return (
    <div
      ref={(el) => {
        viewRef.current = el;
        if (typeof ref === "function") ref(el);
        else if (ref) ref.current = el;
      }}
      className="ui-tamc__view"
      role="region"
      aria-label={`Calls to ${slot.tool.name}`}
      onKeyDown={(e) => {
        if (e.key === "Escape") {
          e.preventDefault();
          e.stopPropagation();
          if (editing) {
            setEditing(false);
            setProblem("");
          } else onBack();
        }
      }}
    >
      <div className="ui-tamc__view-head">
        <button type="button" className="ui-tamc__back" aria-label="Back to the map" onClick={onBack}>
          <ChevronIcon />
        </button>
        <span className="ui-tamc__tile">{slot.tool.icon ?? <ToolGlyph />}</span>
        <span className="ui-tamc__view-name" dir="auto">
          {slot.tool.name}
        </span>
        {slot.tool.description && (
          <span className="ui-tamc__view-desc" dir="auto">
            {slot.tool.description}
          </span>
        )}
        <span className="ui-tamc__view-count">
          {calls.length} {calls.length === 1 ? "call" : "calls"}
        </span>
      </div>

      {calls.length === 0 || !call ? (
        <p className="ui-tamc__none">{agent.name} hasn't called this tool yet.</p>
      ) : (
        <div className="ui-tamc__view-body">
          <div ref={listRef} className="ui-tamc__calls" role="listbox" aria-label={`Calls to ${slot.tool.name}`} onKeyDown={onListKey}>
            {calls.map((c) => (
              <button
                key={c.id}
                ref={(el) => {
                  if (el) itemRefs.current.set(c.id, el);
                  else itemRefs.current.delete(c.id);
                }}
                type="button"
                role="option"
                aria-selected={c.id === call.id}
                aria-label={`${brief(c.input)} ${c.status === "running" ? "running" : c.status === "failed" ? "failed" : took(c.duration)}`}
                tabIndex={c.id === call.id ? 0 : -1}
                className="ui-tamc__call"
                data-status={c.status}
                onClick={() => show(c.id)}
              >
                <span className="ui-tamc__call-icon">{c.status === "running" ? <Spinner /> : c.status === "failed" ? <FailIcon /> : <CheckIcon />}</span>
                <span className="ui-tamc__call-input">{brief(c.input)}</span>
                {c.replay && (
                  <span className="ui-tamc__replayed" title="Replayed">
                    <ReplayIcon />
                  </span>
                )}
                <span className="ui-tamc__call-time">{c.status === "running" ? "…" : took(c.duration)}</span>
              </button>
            ))}
          </div>

          <div className="ui-tamc__detail" key={call.id}>
            <div className="ui-tamc__label">
              <span id={`${uid}-in`}>Input</span>
              {call.at !== undefined && <span>{formatTime(call.at)}</span>}
            </div>
            {editing ? (
              <textarea
                className="ui-tamc__code ui-tamc__edit"
                aria-label="Input to replay with"
                value={draft}
                spellCheck={false}
                autoFocus
                rows={Math.min(10, Math.max(4, draft.split("\n").length + 1))}
                onChange={(e) => {
                  setDraft(e.target.value);
                  setProblem("");
                }}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && (e.metaKey || e.ctrlKey)) {
                    e.preventDefault();
                    run();
                  }
                }}
              />
            ) : (
              <pre className="ui-tamc__code" aria-labelledby={`${uid}-in`}>
                {pretty(call.input)}
              </pre>
            )}
            {problem && (
              <p className="ui-tamc__problem" role="alert">
                {problem}
              </p>
            )}

            <div className="ui-tamc__label">
              <span id={`${uid}-out`}>{call.status === "failed" ? "Error" : "Output"}</span>
              {call.status !== "running" && <span>{took(call.duration)}</span>}
            </div>
            {call.status === "running" ? (
              <div className="ui-tamc__code ui-tamc__wait">
                <Spinner /> Waiting for the result…
              </div>
            ) : call.status === "failed" ? (
              <pre className="ui-tamc__code ui-tamc__code--error" aria-labelledby={`${uid}-out`}>
                {call.error ?? pretty(call.output) ?? "Failed"}
              </pre>
            ) : (
              <pre className="ui-tamc__code" aria-labelledby={`${uid}-out`}>
                {pretty(call.output) || "No output"}
              </pre>
            )}

            {onReplay && (
              <div className="ui-tamc__actions">
                {editing ? (
                  <>
                    <button
                      type="button"
                      className="ui-tamc__btn"
                      onClick={() => {
                        setEditing(false);
                        setProblem("");
                      }}
                    >
                      Cancel
                    </button>
                    <button type="button" className="ui-tamc__btn ui-tamc__btn--primary" onClick={run} title="⌘ Enter">
                      <ReplayIcon />
                      Run
                    </button>
                  </>
                ) : (
                  <>
                    <button
                      type="button"
                      className="ui-tamc__btn"
                      onClick={() => {
                        setDraft(pretty(call.input));
                        setEditing(true);
                      }}
                    >
                      Edit input
                    </button>
                    <button type="button" className="ui-tamc__btn ui-tamc__btn--primary" onClick={() => onReplay(call, call.input, slot.tool, agent)}>
                      <ReplayIcon />
                      Replay
                    </button>
                  </>
                )}
              </div>
            )}
          </div>
        </div>
      )}
    </div>
  );
}

/* ---------- Icons ---------- */

const Svg = ({ children, className }: { children: ReactNode; className?: string }) => (
  <svg className={className} viewBox="0 0 16 16" width="16" height="16" fill="none" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
    {children}
  </svg>
);
const MapIcon = () => (
  <svg className="ui-tamc__mapicon" viewBox="0 0 20 20" width="20" height="20" aria-hidden="true">
    <circle cx="10" cy="10" r="3.2" fill="currentColor" />
    <circle cx="3" cy="10" r="1.4" fill="currentColor" opacity=".55" />
    <circle cx="17" cy="10" r="1.4" fill="currentColor" opacity=".55" />
    <path d="M4.6 10h2.2M13.2 10h2.2M10 3.5v3.2M10 13.3v3.2" stroke="currentColor" strokeWidth="1.3" strokeLinecap="round" opacity=".55" />
  </svg>
);
const Spinner = () => (
  <svg className="ui-tamc__spin" viewBox="0 0 16 16" width="12" height="12" fill="none" aria-hidden="true">
    <circle cx="8" cy="8" r="6" stroke="currentColor" strokeWidth="2" opacity=".25" />
    <path d="M8 2a6 6 0 0 1 6 6" stroke="currentColor" strokeWidth="2" strokeLinecap="round" />
  </svg>
);
const ChevronIcon = () => (
  <Svg>
    <path d="m10 3.5-4.5 4.5 4.5 4.5" />
  </Svg>
);
const CheckIcon = () => (
  <Svg>
    <path d="m3.5 8.5 3 3 6-7" />
  </Svg>
);
const FailIcon = () => (
  <Svg>
    <circle cx="8" cy="8" r="6" />
    <path d="M8 5v3.5M8 11h.01" />
  </Svg>
);
const ReplayIcon = () => (
  <Svg className="ui-tamc__replay-icon">
    <path d="M3 8a5 5 0 1 0 1.5-3.6" />
    <path d="M3 2.5v2.5h2.5" />
  </Svg>
);
const ToolGlyph = () => (
  <Svg>
    <path d="M9.8 2.6a3.3 3.3 0 0 0-3.9 4.3L2.6 10.2a1.3 1.3 0 0 0 1.9 1.9l3.3-3.3a3.3 3.3 0 0 0 4.3-3.9L10.3 6.7 8.9 6.3l-.4-1.4Z" />
  </Svg>
);
const AgentGlyph = () => (
  <Svg>
    <rect x="3" y="5" width="10" height="8" rx="2.5" />
    <path d="M8 2.5V5M6 9h.01M10 9h.01" />
  </Svg>
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors as variables – override them on .ui-tamc. Line colors are solid, so lines that run together keep their color */
.ui-tamc {
  --ui-tamc-card: var(--aui-surface, #ffffff);
  --ui-tamc-strong: var(--aui-ink, #000000);
  --ui-tamc-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-tamc-text: var(--aui-muted, rgba(0, 0, 0, 0.61));
  --ui-tamc-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-tamc-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-tamc-line: var(--aui-border, rgba(0, 0, 0, 0.08));
  --ui-tamc-chip: rgba(0, 0, 0, 0.05);
  --ui-tamc-code: #fafafa;
  --ui-tamc-used: #8ec8f6;
  --ui-tamc-off: #d2d2d2;
  --ui-tamc-glint: #1f7ae0;
  --ui-tamc-dim: 0.48;
  --ui-tamc-blue: #1a73e8;
  --ui-tamc-blue-bg: #e6f1fd;
  --ui-tamc-red: #d93025;
  --ui-tamc-red-bg: #fdeceb;
  --ui-tamc-amber: #9a6700;
  --ui-tamc-amber-bg: #fbf1cf;
  --ui-tamc-green: #1e8a4f;
  --ui-tamc-green-bg: #e5f5ec;
  /* Strokes are shadows: a 0.5px hairline plus a soft lift */
  --ui-tamc-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 1px -1px rgba(0, 0, 0, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.05);
  --ui-tamc-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 1px 1px -1px rgba(0, 0, 0, 0.12), 0 2px 6px 0 rgba(0, 0, 0, 0.06);
  --ui-tamc-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-tamc-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  --ui-tamc-mono: var(--aui-font-mono, ui-monospace, "SF Mono", Menlo, monospace);
  box-sizing: border-box;
  container-type: inline-size;
  width: 100%;
  max-width: 680px;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  line-height: 20px;
  color: var(--ui-tamc-ink);
  -webkit-font-smoothing: antialiased;
}
.ui-tamc *, .ui-tamc *::before, .ui-tamc *::after { box-sizing: border-box; }
:where(.ui-tamc) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-tamc) svg { display: block; flex: none; }
.ui-tamc button:focus-visible, .ui-tamc textarea:focus-visible { outline: 2px solid var(--ui-tamc-focus); outline-offset: 2px; }

/* ---------- Bar ---------- */
.ui-tamc__bar { display: flex; align-items: center; gap: 8px; height: 28px; margin-bottom: 8px; }
.ui-tamc__mapicon { width: 18px; height: 18px; color: var(--ui-tamc-muted); }
.ui-tamc__title { flex: 1; min-width: 0; margin: 0; overflow: hidden; color: var(--ui-tamc-strong); font-size: 14px; font-weight: 500; line-height: 20px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__counts { display: flex; align-items: center; gap: 10px; color: var(--ui-tamc-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-tamc__count { text-align: end; }
.ui-tamc__running {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  height: 22px;
  padding: 0 7px;
  border-radius: 6px;
  background: var(--ui-tamc-blue-bg);
  color: var(--ui-tamc-blue);
  font-weight: 500;
  opacity: 0;
  transform: scale(0.92);
  transition: opacity 220ms ease, transform 300ms var(--ui-tamc-ease);
}
.ui-tamc__running[data-on] { opacity: 1; transform: none; }

/* ---------- Body: the tabs and the map sit right on the page – no tray, no card ---------- */
.ui-tamc__tabs { display: flex; flex-wrap: wrap; gap: 6px; padding: 0 0 16px; }
.ui-tamc__tab {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  height: 28px;
  padding: 0 10px 0 4px;
  border-radius: 8px;
  background: var(--ui-tamc-chip);
  color: var(--ui-tamc-text);
  font-size: 13px;
  white-space: nowrap;
  transition: background-color 160ms ease, box-shadow 160ms ease, color 160ms ease;
}
.ui-tamc__tab:hover { color: var(--ui-tamc-ink); }
.ui-tamc__tab[aria-selected="true"] { background: var(--ui-tamc-card); color: var(--ui-tamc-strong); box-shadow: var(--ui-tamc-shadow); }
.ui-tamc__tab-mark { display: grid; place-items: center; width: 20px; height: 20px; border-radius: 6px; background: var(--ui-tamc-card); box-shadow: 0 0 0 0.5px var(--ui-tamc-line); }
.ui-tamc__tab-mark svg { width: 13px; height: 13px; }

.ui-tamc__panel { position: relative; transition: height 420ms var(--ui-tamc-ease); }
.ui-tamc__stage { display: grid; }
.ui-tamc__stage > * { grid-area: 1 / 1; }

/* ---------- Map: tools left and right, the agent in the middle, lines between ---------- */
.ui-tamc__map {
  display: grid;
  grid-template-columns: 130px minmax(36px, 1fr) minmax(170px, 200px) minmax(36px, 1fr) 130px;
  align-items: center;
  align-self: start;
  transition: opacity 260ms ease;
}
.ui-tamc__map[data-hidden] { opacity: 0; }
.ui-tamc__col { display: flex; flex-direction: column; gap: 12px; }
.ui-tamc__lines { display: block; overflow: visible; }

.ui-tamc__line { fill: none; stroke-width: 1.5; stroke-linecap: round; stroke-linejoin: round; }
.ui-tamc__line--off { stroke: var(--ui-tamc-off); stroke-dasharray: 2 4; }
.ui-tamc__line--on {
  stroke: var(--ui-tamc-used);
  stroke-dasharray: 100 100;
  stroke-dashoffset: 0;
  animation: ui-tamc-draw 700ms var(--ui-tamc-ease) both;
  animation-delay: calc(var(--i, 0) * 40ms);
}
.ui-tamc__glint {
  fill: none;
  stroke: var(--ui-tamc-glint);
  stroke-width: 1.75;
  stroke-linecap: round;
  stroke-dasharray: 12 188;
  animation: ui-tamc-glint 1400ms linear infinite;
}
.ui-tamc__notch { fill: var(--ui-tamc-card); stroke: var(--ui-tamc-used); stroke-width: 1.5; }

.ui-tamc__tool {
  position: relative;
  display: flex;
  align-items: flex-start;
  gap: 8px;
  width: 130px;
  height: 46px;
  padding: 6px 8px 6px 7px;
  border-radius: 10px;
  background: var(--ui-tamc-card);
  box-shadow: var(--ui-tamc-shadow);
  text-align: start;
  transition: background-color 360ms ease, box-shadow 160ms ease, opacity 360ms ease;
}
.ui-tamc__tool[data-access]:hover { box-shadow: var(--ui-tamc-shadow-hover); }
.ui-tamc__tool:disabled { cursor: default; background: var(--ui-tamc-code); box-shadow: 0 0 0 0.5px var(--ui-tamc-line); }
.ui-tamc__tool:disabled > * { opacity: var(--ui-tamc-dim); transition: opacity 360ms ease; }
.ui-tamc__tile {
  display: grid;
  place-items: center;
  flex: none;
  width: 18px;
  height: 18px;
  border-radius: 5px;
  background: var(--ui-tamc-card);
  box-shadow: 0 0 0 0.5px var(--ui-tamc-line);
  color: var(--ui-tamc-text);
}
.ui-tamc__tile svg { width: 12px; height: 12px; }
.ui-tamc__tool-text { display: grid; flex: 1; min-width: 0; }
.ui-tamc__tool-name { overflow: hidden; color: var(--ui-tamc-strong); font-size: 13px; font-weight: 500; line-height: 18px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__tool-state { display: flex; min-width: 0; overflow: hidden; color: var(--ui-tamc-muted); font-size: 11.5px; line-height: 16px; white-space: nowrap; text-overflow: ellipsis; margin-top: 1px; }
.ui-tamc__times { position: absolute; top: 6px; inset-inline-end: 9px; color: var(--ui-tamc-muted); font-size: 11.5px; line-height: 18px; font-variant-numeric: tabular-nums; }

.ui-tamc__badge {
  display: inline-flex;
  align-items: center;
  gap: 4px;
  height: 17px;
  padding: 0 5px;
  border-radius: 4px;
  font-size: 11.5px;
  font-weight: 500;
  line-height: 17px;
  animation: ui-tamc-fade 260ms var(--ui-tamc-ease) both;
}
.ui-tamc__badge[data-tone="blue"], .ui-tamc__badge[data-tone="running"] { background: var(--ui-tamc-blue-bg); color: var(--ui-tamc-blue); }
.ui-tamc__badge[data-tone="red"], .ui-tamc__badge[data-tone="failed"] { background: var(--ui-tamc-red-bg); color: var(--ui-tamc-red); }
.ui-tamc__badge[data-tone="waiting"] { background: var(--ui-tamc-amber-bg); color: var(--ui-tamc-amber); }
.ui-tamc__badge[data-tone="done"] { background: var(--ui-tamc-green-bg); color: var(--ui-tamc-green); }
.ui-tamc__badge[data-tone="queued"] { background: var(--ui-tamc-chip); color: var(--ui-tamc-muted); }

.ui-tamc__agent {
  position: relative;
  overflow: hidden;
  min-height: 88px;
  padding: 10px 10px 12px;
  border-radius: 12px;
  background: var(--ui-tamc-card);
  box-shadow: var(--ui-tamc-shadow);
}
.ui-tamc__agent-in { animation: ui-tamc-rise 460ms var(--ui-tamc-ease) both; }
.ui-tamc__agent-head { display: flex; align-items: flex-start; gap: 8px; }
.ui-tamc__tile--agent { width: 24px; height: 24px; margin-top: 2px; border-radius: 7px; }
.ui-tamc__tile--agent svg { width: 14px; height: 14px; }
.ui-tamc__agent-id { display: grid; flex: 1; min-width: 0; }
.ui-tamc__agent-name { overflow: hidden; color: var(--ui-tamc-strong); font-size: 14px; font-weight: 500; line-height: 19px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__agent-model { overflow: hidden; color: var(--ui-tamc-muted); font-size: 11.5px; line-height: 15px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__status { flex: none; height: 20px; padding: 0 7px; border-radius: 6px; font-size: 12px; }
.ui-tamc__task { margin: 8px 0 0; color: var(--ui-tamc-text); font-size: 12.5px; line-height: 17px; overflow-wrap: anywhere; }

.ui-tamc__spin { animation: ui-tamc-spin 800ms linear infinite; }

/* ---------- Calls view: a white card that slides in over the map ---------- */
.ui-tamc__view {
  align-self: start;
  min-height: 100%;
  padding: 10px 12px 14px;
  border-radius: 12px;
  background: var(--ui-tamc-card);
  box-shadow: var(--ui-tamc-shadow), 0 6px 18px -6px rgba(0, 0, 0, 0.08);
  animation: ui-tamc-slide 380ms var(--ui-tamc-ease) both;
}
.ui-tamc__view-head { display: flex; align-items: center; gap: 8px; min-height: 32px; margin-bottom: 10px; }
.ui-tamc__back { display: grid; place-items: center; width: 28px; height: 28px; margin-inline-start: -4px; border-radius: 7px; color: var(--ui-tamc-muted); }
.ui-tamc__back:hover { background: var(--ui-tamc-code); color: var(--ui-tamc-ink); }
.ui-tamc__back svg { width: 14px; height: 14px; }
:where([dir="rtl"]) .ui-tamc__back svg { transform: scaleX(-1); }
.ui-tamc__view-head .ui-tamc__tile { width: 20px; height: 20px; }
.ui-tamc__view-name { color: var(--ui-tamc-strong); font-size: 14px; font-weight: 500; white-space: nowrap; }
.ui-tamc__view-desc { flex: 1; min-width: 0; overflow: hidden; color: var(--ui-tamc-muted); font-size: 13px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__view-count { margin-inline-start: auto; color: var(--ui-tamc-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ui-tamc__none { margin: 6px 0 4px; color: var(--ui-tamc-muted); }

.ui-tamc__view-body { display: grid; grid-template-columns: minmax(0, 0.95fr) minmax(0, 1.25fr); gap: 14px; }
.ui-tamc__calls { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ui-tamc__call {
  display: flex;
  align-items: center;
  gap: 8px;
  width: 100%;
  height: 30px;
  padding: 0 8px;
  border-radius: 7px;
  color: var(--ui-tamc-text);
  text-align: start;
  transition: background-color 140ms ease;
}
.ui-tamc__call:hover { background: var(--ui-tamc-code); }
.ui-tamc__call[aria-selected="true"] { background: var(--ui-tamc-chip); color: var(--ui-tamc-ink); }
.ui-tamc__call:focus-visible { outline-offset: -2px; }
.ui-tamc__call-icon { display: grid; place-items: center; width: 14px; color: var(--ui-tamc-muted); }
.ui-tamc__call-icon svg { width: 13px; height: 13px; }
.ui-tamc__call[data-status="failed"] .ui-tamc__call-icon { color: var(--ui-tamc-red); }
.ui-tamc__call[data-status="running"] .ui-tamc__call-icon { color: var(--ui-tamc-blue); }
.ui-tamc__call-input { flex: 1; min-width: 0; overflow: hidden; font-family: var(--ui-tamc-mono); font-size: 12px; text-overflow: ellipsis; white-space: nowrap; }
.ui-tamc__call-time { flex: none; color: var(--ui-tamc-muted); font-size: 12px; font-variant-numeric: tabular-nums; }
.ui-tamc__replayed { color: var(--ui-tamc-muted); }
.ui-tamc__replayed svg { width: 12px; height: 12px; }

.ui-tamc__detail { display: flex; flex-direction: column; min-width: 0; animation: ui-tamc-fade 240ms ease both; }
.ui-tamc__label { display: flex; justify-content: space-between; gap: 8px; margin: 0 0 4px; color: var(--ui-tamc-muted); font-size: 11px; font-weight: 500; letter-spacing: 0.06em; line-height: 16px; text-transform: uppercase; }
.ui-tamc__label > span + span { letter-spacing: 0; text-transform: none; font-variant-numeric: tabular-nums; }
.ui-tamc__code {
  max-height: 168px;
  margin: 0 0 10px;
  padding: 8px 10px;
  overflow: auto;
  border: 0;
  border-radius: 8px;
  background: var(--ui-tamc-code);
  box-shadow: inset 0 0 0 0.5px var(--ui-tamc-line);
  color: var(--ui-tamc-ink);
  font-family: var(--ui-tamc-mono);
  font-size: 12px;
  line-height: 17px;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.ui-tamc__code--error { background: var(--ui-tamc-red-bg); box-shadow: none; color: var(--ui-tamc-red); font-family: inherit; }
.ui-tamc__edit { display: block; width: 100%; resize: vertical; background: var(--ui-tamc-card); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ui-tamc-line) 50%, var(--ui-tamc-muted)); }
.ui-tamc__edit:focus-visible { outline-offset: 0; }
.ui-tamc__wait { display: flex; align-items: center; gap: 8px; color: var(--ui-tamc-muted); font-family: inherit; }
.ui-tamc__wait svg { color: var(--ui-tamc-blue); }
.ui-tamc__problem { margin: -4px 0 10px; color: var(--ui-tamc-red); font-size: 12px; line-height: 16px; }
.ui-tamc__actions { display: flex; justify-content: flex-end; gap: 8px; margin-top: 4px; }
.ui-tamc__btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 30px;
  padding: 0 11px;
  border-radius: 8px;
  background: var(--ui-tamc-card);
  box-shadow: var(--ui-tamc-shadow);
  color: var(--ui-tamc-strong);
  font-size: 13px;
  font-weight: 500;
  transition: background-color 140ms ease, transform 140ms ease;
}
.ui-tamc__btn:hover { background: var(--ui-tamc-code); }
.ui-tamc__btn:active { transform: scale(0.98); }
.ui-tamc__btn--primary { background: rgba(0, 0, 0, 0.88); box-shadow: none; color: #fcfcfc; }
.ui-tamc__btn--primary:hover { background: rgba(0, 0, 0, 0.8); }
.ui-tamc__replay-icon { width: 14px; height: 14px; }

@keyframes ui-tamc-draw { from { stroke-dashoffset: 100; } }
@keyframes ui-tamc-glint { from { stroke-dashoffset: 12; } to { stroke-dashoffset: -100; } }
@keyframes ui-tamc-spin { to { transform: rotate(360deg); } }
@keyframes ui-tamc-fade { from { opacity: 0; } }
@keyframes ui-tamc-rise { from { opacity: 0; transform: translateY(8px); } }
@keyframes ui-tamc-slide { from { opacity: 0; transform: translateY(10px) scale(0.985); } }

/* Touch screens: bigger targets */
@media (pointer: coarse) {
  .ui-tamc__tab { height: 36px; }
  .ui-tamc__call, .ui-tamc__btn, .ui-tamc__back { min-height: 36px; }
}

/* Narrow: the tools sit in a grid under the agent and the lines give way */
@container (max-width: 539px) {
  .ui-tamc__map { grid-template-columns: 1fr 1fr; gap: 8px; padding: 0; }
  .ui-tamc__col { display: contents; }
  .ui-tamc__lines { display: none; }
  .ui-tamc__agent { grid-column: 1 / -1; order: -1; margin-bottom: 6px; }
  .ui-tamc__tool { width: auto; }
  .ui-tamc__view-body { grid-template-columns: 1fr; }
  .ui-tamc__counts .ui-tamc__count:last-child { display: none; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-tamc *, .ui-tamc *::before, .ui-tamc *::after { animation: none !important; transition: none !important; }
  .ui-tamc__glint { display: none; }
}

/* Dark mode: follows a .dark class or data-theme="dark" on any ancestor, e.g. <html> */
:where(.dark, [data-theme="dark"]) .ui-tamc {
  --ui-tamc-card: var(--aui-surface, #1c1c1e);
  --ui-tamc-strong: var(--aui-ink, #ffffff);
  --ui-tamc-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-tamc-text: var(--aui-muted, rgba(255, 255, 255, 0.62));
  --ui-tamc-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-tamc-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.3));
  --ui-tamc-line: var(--aui-border, rgba(255, 255, 255, 0.1));
  --ui-tamc-chip: rgba(255, 255, 255, 0.07);
  --ui-tamc-code: #212123;
  --ui-tamc-used: #2f86e8;
  --ui-tamc-off: #4a4a50;
  --ui-tamc-glint: #9fd0ff;
  --ui-tamc-dim: 0.42;
  --ui-tamc-blue: #6cb6ff;
  --ui-tamc-blue-bg: rgba(56, 139, 253, 0.18);
  --ui-tamc-red: #ff8a7a;
  --ui-tamc-red-bg: rgba(255, 107, 95, 0.16);
  --ui-tamc-amber: #f2c94c;
  --ui-tamc-amber-bg: rgba(242, 201, 76, 0.14);
  --ui-tamc-green: #41bd74;
  --ui-tamc-green-bg: rgba(65, 189, 116, 0.15);
  --ui-tamc-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px 0 rgba(0, 0, 0, 0.4);
  --ui-tamc-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 2px 6px 0 rgba(0, 0, 0, 0.45);
  --ui-tamc-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
:where(.dark, [data-theme="dark"]) .ui-tamc__tab-mark,
:where(.dark, [data-theme="dark"]) .ui-tamc__tile { background: #26262a; }
:where(.dark, [data-theme="dark"]) .ui-tamc__btn--primary { background: rgba(255, 255, 255, 0.92); color: #121213; }
:where(.dark, [data-theme="dark"]) .ui-tamc__btn--primary:hover { background: #ffffff; }
`;
