"use client";

import {
  memo,
  useCallback,
  useEffect,
  useId,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
  type PointerEvent as ReactPointerEvent,
} from "react";
import { HugeiconsIcon, type IconSvgElement } from "@hugeicons/react";
import {
  Brain02Icon,
  ArrowDown01Icon,
  ArrowRight01Icon,
  CheckListIcon,
  Comment01Icon,
  Delete02Icon,
  File02Icon,
  Folder01Icon,
  InboxIcon,
  MagicWand01Icon,
  PlusSignIcon,
  Search01Icon,
  Settings01Icon,
  Tick02Icon,
  UserIcon,
} from "@hugeicons/core-free-icons";
import { AppShell, EmptyState, Loading, ShellMenu, Skeleton, useShellWorkArea, type ShellMenuItem, type WorkArea } from "@/components/ui/app-shell";

/*
 * Agent / Memory – an app screen, in a single self-contained file.
 * What the agent knows about you and your work, grouped by where it applies – About you for everything, then one
 * group per project. Every memory says where it came from (the Thread, a decision, your own words or a file) and
 * how often it was used. When the agent recalls one, a soft sheen with a glowing edge runs through its row, the
 * count ticks up and the time says now. What it picks up on its own waits under To review until you keep it.
 * The list is a keyboard tree; the Memory panel edits the words and where it applies. It sits in the shared App
 * Shell; the styles are injected below.
 */

/* ---------- Types ---------- */

/** A time: ms since the epoch, a Date or an ISO string */
export type MemoryTime = number | string | Date;

export type MemorySource = {
  /** thread – said in the Thread · decision – your answer in the Inbox · told – you told it to remember · file – read in a file */
  kind: "thread" | "decision" | "told" | "file";
  /** When it learned it */
  at: MemoryTime;
  /** Your words, shown as a quote */
  quote?: string;
  /** For a decision: the question you answered */
  question?: string;
  /** For a file: its name */
  file?: string;
};

export type MemoryUse = {
  /** The task it was used for */
  task: string;
  /** What it did because of the memory */
  how: string;
  at: MemoryTime;
};

export type AgentMemory = {
  id: string;
  /** What it knows, as one sentence */
  text: string;
  /** The project it applies to – without one it lists under About you and applies everywhere */
  project?: string;
  /** Where it came from */
  source: MemorySource;
  /** How often it was used */
  uses?: number;
  /** When it was last used – a newer value plays the recall sheen on its row */
  usedAt?: MemoryTime;
  /** Where it was used, newest first */
  usedIn?: MemoryUse[];
  /** Picked up on its own: lists under To review until Keep */
  review?: boolean;
};

export type MemoryLabels = {
  memory?: string;
  saved?: string;
  review?: string;
  /** To review below 340px */
  reviewShort?: string;
  waiting?: string;
  aboutYou?: string;
  everywhere?: string;
  remember?: string;
  rememberPlaceholder?: string;
  keep?: string;
  dontKeep?: string;
  forget?: string;
  undo?: string;
  search?: string;
  show?: string;
  appliesTo?: string;
  learned?: string;
  used?: string;
  cameFrom?: string;
  usedWhere?: string;
  notUsed?: string;
  open?: string;
  reviewNote?: string;
  whatItRemembers?: string;
  forgotten?: string;
  notKept?: string;
  kept?: string;
  remembered?: string;
  restored?: string;
  moved?: string;
  edited?: string;
  emptyTitle?: string;
  emptyText?: string;
  reviewEmptyTitle?: string;
  reviewEmptyText?: string;
  noMatchTitle?: string;
  noMatchText?: string;
  clearSearch?: string;
  nothingOpen?: string;
  nothingOpenText?: string;
  loading?: string;
  /** Source words: "From the Thread", "From a decision", "You told it", "From {file}" */
  fromThread?: string;
  fromDecision?: string;
  fromTold?: string;
  fromFile?: string;
  /** Source column: "Thread", "Decision", "You" */
  colThread?: string;
  colDecision?: string;
  colTold?: string;
  /** Who said it: "You, in the Thread", "You, in the Inbox", "You, to the agent" */
  byThread?: string;
  byDecision?: string;
  byTold?: string;
};

export type AgentMemoryScreenProps = {
  /** Every memory. Pass a stable array (state): the screen follows it, and when a memory's usedAt moves on, its row lights up */
  memories: AgentMemory[];
  /** The projects, in the order their groups show – and the choices for Applies to. Default: in the order they appear */
  projects?: string[];
  /** The list the screen opens with */
  defaultTab?: "saved" | "review";
  /** The memory open on the right when the screen starts */
  defaultSelected?: string | null;
  /** The Inbox count in the sidebar */
  inboxCount?: number;
  /** Called when a memory is opened */
  onSelect?: (id: string) => void;
  /** Called with a memory you added with Remember – source told, at the top of its group */
  onCreate?: (memory: AgentMemory) => void;
  /** Called with the whole memory when you edit its words or where it applies – and when Undo takes a Keep back (review: true) */
  onChange?: (memory: AgentMemory) => void;
  /** Called once a forgotten (or not kept) memory's row has folded away */
  onForget?: (id: string) => void;
  /** Called when Undo brings it back – index is where it was in the list */
  onRestore?: (memory: AgentMemory, index: number) => void;
  /** Called with Keep on a memory under To review */
  onKeep?: (id: string) => void;
  /** Called with Open next to where it came from – without it the screen calls onNavigate("Thread"), or onNavigate("Agent Inbox") for a decision */
  onOpenSource?: (memory: AgentMemory) => void;
  /** Called with the label of a sidebar item */
  onNavigate?: (label: string) => void;
  /** The workspace in the sidebar */
  workspace?: string;
  /** Labels, e.g. for a translation */
  labels?: MemoryLabels;
  /** Account at the bottom of the sidebar */
  user?: { name: string; avatar?: string };
  /** While your memories load: gray rows under gray group heads, in the shape of the real ones */
  loading?: boolean;
  /** No memories at all: Nothing remembered yet, with a Remember button */
  empty?: boolean;
  /** Extra class on the root */
  className?: string;
};

const L: Required<MemoryLabels> = {
  memory: "Memory",
  saved: "Saved",
  review: "To review",
  reviewShort: "Review",
  waiting: "waiting",
  aboutYou: "About you",
  everywhere: "Everywhere",
  remember: "Remember",
  rememberPlaceholder: "Tell it something to remember…",
  keep: "Keep",
  dontKeep: "Don't keep",
  forget: "Forget",
  undo: "Undo",
  search: "Search memory",
  show: "Show",
  appliesTo: "Applies to",
  learned: "Learned",
  used: "Used",
  cameFrom: "Where it came from",
  usedWhere: "Where it was used",
  notUsed: "Not used yet",
  open: "Open",
  reviewNote: "It picked this up on its own and won't use it until you keep it",
  whatItRemembers: "What it remembers",
  forgotten: "Forgotten",
  notKept: "Not kept",
  kept: "Kept – it uses this from now on",
  remembered: "Remembered",
  restored: "Brought back",
  moved: "Applies to {where} now",
  edited: "Saved your words",
  emptyTitle: "Nothing remembered yet",
  emptyText: "What you tell it, decide in the Inbox or say in the Thread shows up here.",
  reviewEmptyTitle: "Nothing to review",
  reviewEmptyText: "What it picks up on its own waits here for your OK.",
  noMatchTitle: "Nothing matches",
  noMatchText: "Try other words – or show everything.",
  clearSearch: "Show all",
  nothingOpen: "Nothing open",
  nothingOpenText: "Pick a memory on the left to see where it came from and where it was used.",
  loading: "Loading memories",
  fromThread: "From the Thread",
  fromDecision: "From a decision",
  fromTold: "You told it",
  fromFile: "From {file}",
  colThread: "Thread",
  colDecision: "Decision",
  colTold: "You",
  byThread: "You, in the Thread",
  byDecision: "You, in the Inbox",
  byTold: "You, to the agent",
};

/* ---------- Time and numbers ---------- */

const toMs = (t: MemoryTime | undefined) => (t == null ? NaN : t instanceof Date ? t.getTime() : typeof t === "number" ? t : Date.parse(t));
const DAY = 86_400_000;
const dayStart = (ms: number) => {
  const d = new Date(ms);
  d.setHours(0, 0, 0, 0);
  return d.getTime();
};
const fill = (s: string, v: Record<string, string>) => s.replace(/\{(\w+)\}/g, (_, k: string) => v[k] ?? "");

/** The row's short time: now, 26m, 5h, 2d, 3w – a date from another year carries the year */
function shortAgo(ms: number, now: number) {
  if (!Number.isFinite(ms)) return "";
  const m = Math.floor(Math.max(0, now - ms) / 60_000);
  if (m < 1) return "now";
  if (m < 60) return `${m}m`;
  const h = Math.floor(m / 60);
  if (h < 24) return `${h}h`;
  const d = Math.max(1, Math.round((dayStart(now) - dayStart(ms)) / DAY));
  if (d < 7) return `${d}d`;
  if (d < 365) return `${Math.floor(d / 7)}w`;
  return String(new Date(ms).getFullYear());
}

/** The panel's time: just now, 12 minutes ago, yesterday, 16 days ago, Oct 13 – or Oct 13, 2025 */
function ago(ms: number, now: number) {
  if (!Number.isFinite(ms)) return "";
  const s = Math.max(0, now - ms) / 1000;
  if (s < 60) return "just now";
  const m = Math.floor(s / 60);
  if (m < 60) return m === 1 ? "1 minute ago" : `${m} minutes ago`;
  const h = Math.floor(m / 60);
  const days = Math.round((dayStart(now) - dayStart(ms)) / DAY);
  if (days === 1 && h >= 8) return "yesterday";
  if (h < 24) return h === 1 ? "1 hour ago" : `${h} hours ago`;
  if (days < 1) return `${h} hours ago`;
  if (days === 1) return "yesterday";
  if (days < 28) return `${days} days ago`;
  const d = new Date(ms);
  const sameYear = d.getFullYear() === new Date(now).getFullYear();
  return d.toLocaleDateString("en-US", sameYear ? { month: "short", day: "numeric" } : { month: "short", day: "numeric", year: "numeric" });
}

const compact = new Intl.NumberFormat("en", { notation: "compact", maximumFractionDigits: 1 });
const whole = new Intl.NumberFormat("en");
const times = (n: number) => (n === 1 ? "once" : n === 2 ? "twice" : `${whole.format(n)} times`);

function useNow(step = 30_000) {
  const [now, setNow] = useState(() => Date.now());
  useEffect(() => {
    const t = window.setInterval(() => setNow(Date.now()), step);
    return () => window.clearInterval(t);
  }, [step]);
  return [now, setNow] as const;
}

/** The latest value in a ref, for stable handlers – updated after each render */
function useLatest<T>(value: T) {
  const ref = useRef(value);
  useLayoutEffect(() => {
    ref.current = value;
  });
  return ref;
}

const isTyping = (t: EventTarget | null) =>
  t instanceof HTMLElement && (t.isContentEditable || t.tagName === "INPUT" || t.tagName === "TEXTAREA" || t.tagName === "SELECT");

/* ---------- Groups ---------- */

const ABOUT = "__about-you__";
const TONES = ["#0090ff", "#30a46c", "#f28a2e", "#e5484d", "#8e4ec6", "#12a594", "#d6409f"];
const VIOLET = "#a651f0";
const SOURCE_ICON: Record<MemorySource["kind"], IconSvgElement> = { thread: Comment01Icon, decision: InboxIcon, told: UserIcon, file: File02Icon };

type Tab = "saved" | "review";
type Item = { type: "group"; key: string } | { type: "row"; id: string; group: string };
type Toast = { id: number; text: string; undo: () => void };

/* ---------- Screen ---------- */

export function AgentMemoryScreen({
  memories,
  projects,
  defaultTab = "saved",
  defaultSelected = "friday",
  inboxCount = 5,
  onSelect,
  onCreate,
  onChange,
  onForget,
  onRestore,
  onKeep,
  onOpenSource,
  onNavigate,
  workspace = "Fieldwork",
  labels,
  user = { name: "Alex Morgan" },
  loading,
  empty,
  className,
}: AgentMemoryScreenProps) {
  const l = useMemo(() => ({ ...L, ...labels }), [labels]);
  const [now, setNow] = useNow();
  const uid = useId().replace(/[^a-zA-Z0-9_-]/g, "");
  const pageRef = useRef<HTMLDivElement>(null);
  const paneRef = useRef<HTMLDivElement>(null);
  const treeRef = useRef<HTMLDivElement>(null);
  const searchRef = useRef<HTMLInputElement>(null);
  const composerRef = useRef<HTMLInputElement>(null);
  const waRef = useRef<WorkArea | null>(null);

  const [tab, setTab] = useState<Tab>(defaultTab);
  const [query, setQuery] = useState("");
  const [selected, setSelected] = useState<string | null>(defaultSelected);
  const [focusKey, setFocusKey] = useState<string | null>(null);
  const [folded, setFolded] = useState<Set<string>>(() => new Set());
  const [live, setLive] = useState("");
  const [toast, setToast] = useState<Toast | null>(null);
  const [composer, setComposer] = useState<{ open: boolean; text: string; project?: string }>({ open: false, text: "" });

  // Local changes on top of the memories prop – a new object from the parent for that memory takes over again
  const [patches, setPatches] = useState<Map<string, { base: AgentMemory; patch: Partial<AgentMemory> }>>(() => new Map());
  const [created, setCreated] = useState<AgentMemory[]>([]);
  const [hidden, setHidden] = useState<Set<string>>(() => new Set());
  const [leaving, setLeaving] = useState<Set<string>>(() => new Set());
  const [arrived, setArrived] = useState<Set<string>>(() => new Set());
  const [recalls, setRecalls] = useState<Record<string, number>>({});

  /* ----- The memories as the screen shows them ----- */

  const merged = useMemo(() => {
    if (loading || empty) return [] as AgentMemory[];
    const ids = new Set(memories.map((m) => m.id));
    const base = [...created.filter((m) => !ids.has(m.id)), ...memories];
    return base.map((m) => {
      const p = patches.get(m.id);
      return p && (p.base === m || created.includes(m)) ? { ...m, ...p.patch } : m;
    });
  }, [memories, created, patches, loading, empty]);

  const visibleAll = useMemo(() => merged.filter((m) => !hidden.has(m.id)), [merged, hidden]);
  const byId = useMemo(() => new Map(merged.map((m) => [m.id, m])), [merged]);

  const projectList = useMemo(() => {
    const out = [...(projects ?? [])];
    for (const m of merged) if (m.project && !out.includes(m.project)) out.push(m.project);
    return out;
  }, [projects, merged]);
  const toneOf = useCallback((p?: string) => (p ? TONES[Math.max(0, projectList.indexOf(p)) % TONES.length] : VIOLET), [projectList]);

  const savedCount = visibleAll.filter((m) => !m.review).length;
  const reviewCount = visibleAll.filter((m) => m.review).length;

  const q = query.trim().toLowerCase();
  const sourceCol = useCallback(
    (m: AgentMemory) => (m.source.kind === "file" ? (m.source.file ?? "") : m.source.kind === "decision" ? l.colDecision : m.source.kind === "told" ? l.colTold : l.colThread),
    [l],
  );

  const groups = useMemo(() => {
    const list = visibleAll.filter((m) => (tab === "review" ? m.review : !m.review));
    const match = q
      ? list.filter((m) => [m.text, m.project ?? l.aboutYou, sourceCol(m), m.source.quote, m.source.question].some((s) => s?.toLowerCase().includes(q)))
      : list;
    const keys = [ABOUT, ...projectList];
    return keys
      .map((key) => ({
        key,
        name: key === ABOUT ? l.aboutYou : key,
        tone: toneOf(key === ABOUT ? undefined : key),
        rows: match.filter((m) => (key === ABOUT ? !m.project : m.project === key)),
      }))
      .filter((g) => g.rows.length > 0);
  }, [visibleAll, tab, q, projectList, l, toneOf, sourceCol]);

  // The tree's items in order: heads, then the rows of open groups
  const items: Item[] = useMemo(() => {
    const out: Item[] = [];
    for (const g of groups) {
      out.push({ type: "group", key: g.key });
      if (!folded.has(g.key) || q) for (const m of g.rows) out.push({ type: "row", id: m.id, group: g.key });
    }
    return out;
  }, [groups, folded, q]);
  const keyOf = (it: Item) => (it.type === "group" ? `g:${it.key}` : `r:${it.id}`);
  const tabbable = useMemo(() => {
    if (focusKey && items.some((it) => keyOf(it) === focusKey)) return focusKey;
    if (selected && items.some((it) => it.type === "row" && it.id === selected)) return `r:${selected}`;
    return items[0] ? keyOf(items[0]) : null;
  }, [items, focusKey, selected]);

  const open = selected ? (byId.get(selected) ?? null) : null;
  const openShown = open && !hidden.has(open.id) ? open : null;

  /* ----- Recall: a newer usedAt lights the row up ----- */

  const prevUsed = useRef<Map<string, number>>(new Map());
  useEffect(() => {
    const bumped: string[] = [];
    for (const m of memories) {
      const at = toMs(m.usedAt);
      const before = prevUsed.current.get(m.id);
      if (before !== undefined && Number.isFinite(at) && at > before) bumped.push(m.id);
      prevUsed.current.set(m.id, Number.isFinite(at) ? at : -Infinity);
    }
    if (bumped.length) {
      setNow(Date.now());
      setRecalls((r) => {
        const next = { ...r };
        for (const id of bumped) next[id] = (next[id] ?? 0) + 1;
        return next;
      });
    }
  }, [memories, setNow]);

  /* ----- Actions ----- */

  const announce = (text: string) => setLive((prev) => (prev === text ? `${text} ` : text));

  const openWorkArea = () => {
    // On a phone the Memory panel is the App Shell's sheet from the right
    const narrow = (pageRef.current?.closest(".ui-as") as HTMLElement | null)?.dataset.narrow !== undefined;
    const wa = waRef.current;
    if (!narrow || !wa) return;
    if (wa.isOpen) {
      wa.setOpen(false);
      requestAnimationFrame(() => wa.show("panel"));
    } else wa.show("panel");
  };

  const select = useCallback(
    (id: string, viaSheet = true) => {
      setSelected(id);
      setFocusKey(`r:${id}`);
      onSelect?.(id);
      if (viaSheet) openWorkArea();
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [onSelect],
  );

  const patch = useCallback(
    (m: AgentMemory, p: Partial<AgentMemory>) => {
      const base = memories.find((x) => x.id === m.id) ?? m;
      setPatches((map) => {
        const prev = map.get(m.id);
        const keepPrev = prev && prev.base === base ? prev.patch : {};
        return new Map(map).set(m.id, { base, patch: { ...keepPrev, ...p } });
      });
    },
    [memories],
  );

  const indexOf = (id: string) => {
    const i = memories.findIndex((m) => m.id === id);
    return i < 0 ? created.findIndex((m) => m.id === id) : i;
  };

  /** Folds a row away to the side, then hides it; Undo brings it back for five seconds */
  const remove = useCallback(
    (m: AgentMemory, kind: "forget" | "dontKeep") => {
      if (leaving.has(m.id)) return;
      const index = indexOf(m.id);
      // The next row takes the selection and the focus
      const at = items.findIndex((it) => it.type === "row" && it.id === m.id);
      const after = items.slice(at + 1).find((it) => it.type === "row") ?? [...items.slice(0, Math.max(0, at))].reverse().find((it) => it.type === "row");
      const nextId = after && after.type === "row" ? after.id : null;
      const hadFocus = !!treeRef.current?.contains(document.activeElement);
      setLeaving((s) => new Set(s).add(m.id));
      window.setTimeout(
        () => {
          setHidden((s) => new Set(s).add(m.id));
          setLeaving((s) => {
            const n = new Set(s);
            n.delete(m.id);
            return n;
          });
          onForget?.(m.id);
        },
        matchMedia("(prefers-reduced-motion: reduce)").matches ? 0 : 360,
      );
      if (selected === m.id) {
        setSelected(nextId);
        if (nextId) onSelect?.(nextId);
      }
      if (nextId) {
        setFocusKey(`r:${nextId}`);
        if (hadFocus) requestAnimationFrame(() => treeRef.current?.querySelector<HTMLElement>(`[data-key="r:${CSS.escape(nextId)}"]`)?.focus());
      }
      const text = kind === "forget" ? l.forgotten : l.notKept;
      announce(`${text}: ${m.text}`);
      const id = Date.now();
      setToast({
        id,
        text,
        undo: () => {
          setHidden((s) => {
            const n = new Set(s);
            n.delete(m.id);
            return n;
          });
          setArrived((s) => new Set(s).add(m.id));
          setSelected(m.id);
          setFocusKey(`r:${m.id}`);
          onRestore?.(m, index);
          announce(`${l.restored}: ${m.text}`);
        },
      });
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [items, leaving, selected, l, onForget, onRestore, onSelect, memories, created],
  );

  const keep = useCallback(
    (m: AgentMemory) => {
      patch(m, { review: false });
      onKeep?.(m.id);
      announce(l.kept);
      setArrived((s) => new Set(s).add(m.id));
      setToast({
        id: Date.now(),
        text: l.kept,
        undo: () => {
          patch(m, { review: true });
          onChange?.({ ...m, review: true });
          announce(`${l.restored}: ${m.text}`);
        },
      });
    },
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [patch, onKeep, onChange, l],
  );

  const create = () => {
    const text = composer.text.trim();
    if (!text) return;
    const at = Date.now();
    const m: AgentMemory = { id: `m-${at.toString(36)}`, text, project: composer.project, source: { kind: "told", at, quote: text }, uses: 0, usedIn: [] };
    setCreated((c) => [m, ...c]);
    setArrived((s) => new Set(s).add(m.id));
    setComposer((c) => ({ ...c, text: "" }));
    setTab("saved");
    setSelected(m.id);
    setFocusKey(`r:${m.id}`);
    setFolded((f) => {
      const n = new Set(f);
      n.delete(m.project ?? ABOUT);
      return n;
    });
    onCreate?.(m);
    onSelect?.(m.id);
    announce(`${l.remembered}: ${text}`);
  };

  const openComposer = () => {
    setTab("saved");
    setComposer((c) => ({ open: true, text: c.open ? c.text : "", project: c.open ? c.project : open?.project }));
    requestAnimationFrame(() => composerRef.current?.focus());
  };

  const openSource = (m: AgentMemory) => {
    if (onOpenSource) onOpenSource(m);
    else onNavigate?.(m.source.kind === "decision" ? "Agent Inbox" : m.source.kind === "file" ? "Files" : "Thread");
  };

  // The toast leaves after five seconds; a new one takes its place
  useEffect(() => {
    if (!toast) return;
    const t = window.setTimeout(() => setToast((x) => (x?.id === toast.id ? null : x)), 5000);
    return () => window.clearTimeout(t);
  }, [toast]);

  /* ----- Keyboard ----- */

  const focusItem = (key: string) => {
    setFocusKey(key);
    const el = treeRef.current?.querySelector<HTMLElement>(`[data-key="${CSS.escape(key)}"]`);
    el?.focus();
    el?.scrollIntoView({ block: "nearest" });
  };

  const toggleGroup = (key: string, to?: boolean) =>
    setFolded((f) => {
      const n = new Set(f);
      const fold = to ?? !n.has(key);
      if (fold) n.add(key);
      else n.delete(key);
      return n;
    });

  const onTreeKey = (e: ReactKeyboardEvent<HTMLDivElement>) => {
    const el = (e.target as HTMLElement).closest<HTMLElement>("[data-key]");
    if (!el || e.metaKey || e.ctrlKey || e.altKey) return;
    const key = el.dataset.key!;
    const i = items.findIndex((it) => keyOf(it) === key);
    const it = items[i];
    if (!it) return;
    const k = e.key;
    if (k === "ArrowDown" || k === "ArrowUp") {
      e.preventDefault();
      const n = items[Math.min(items.length - 1, Math.max(0, i + (k === "ArrowDown" ? 1 : -1)))];
      focusItem(keyOf(n));
    } else if (k === "Home" || k === "End") {
      e.preventDefault();
      focusItem(keyOf(items[k === "Home" ? 0 : items.length - 1]));
    } else if (k === "Enter" || k === " ") {
      e.preventDefault();
      if (it.type === "group") toggleGroup(it.key);
      else select(it.id);
    } else if (k === "ArrowLeft") {
      e.preventDefault();
      if (it.type === "group") toggleGroup(it.key, true);
      else focusItem(`g:${it.group}`);
    } else if (k === "ArrowRight" && it.type === "group") {
      e.preventDefault();
      if (folded.has(it.key) && !q) toggleGroup(it.key, false);
      else {
        const first = items[i + 1];
        if (first?.type === "row") focusItem(keyOf(first));
      }
    } else if ((k === "Delete" || k === "Backspace") && it.type === "row") {
      e.preventDefault();
      const m = byId.get(it.id);
      if (m) remove(m, m.review ? "dontKeep" : "forget");
    }
  };

  const lastPointerIn = useRef(false);
  const keyRef = useLatest((e: KeyboardEvent) => {
    if (e.defaultPrevented || e.metaKey || e.ctrlKey || e.altKey) return;
    const t = e.target as Node | null;
    const inside = !!t && (!!pageRef.current?.contains(t) || !!paneRef.current?.contains(t));
    const onBody = t === document.body || t === document.documentElement;
    if (!inside && !(onBody && lastPointerIn.current)) return;
    if (isTyping(e.target) || (e.target as HTMLElement).closest?.("[role=menu]")) return;
    const k = e.key;
    if (k === "j" || k === "J" || k === "k" || k === "K") {
      e.preventDefault();
      const rows = items.filter((it): it is Extract<Item, { type: "row" }> => it.type === "row");
      if (!rows.length) return;
      const cur = rows.findIndex((r) => `r:${r.id}` === (document.activeElement as HTMLElement | null)?.dataset?.key || r.id === selected);
      const dir = k.toLowerCase() === "j" ? 1 : -1;
      const next = rows[cur < 0 ? (dir === 1 ? 0 : rows.length - 1) : Math.min(rows.length - 1, Math.max(0, cur + dir))];
      focusItem(`r:${next.id}`);
      select(next.id, false);
    } else if (k === "/") {
      e.preventDefault();
      searchRef.current?.focus();
    } else if (k === "n" || k === "N") {
      e.preventDefault();
      openComposer();
    }
  });
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => keyRef.current(e);
    const onDown = (e: PointerEvent) => {
      const t = e.target as Node;
      const shell = pageRef.current?.closest(".ui-as");
      lastPointerIn.current = !!(shell?.contains(t) || pageRef.current?.contains(t) || paneRef.current?.contains(t));
    };
    document.addEventListener("keydown", onKey);
    document.addEventListener("pointerdown", onDown, true);
    return () => {
      document.removeEventListener("keydown", onKey);
      document.removeEventListener("pointerdown", onDown, true);
    };
  }, [keyRef]);

  const onSearchKey = (e: ReactKeyboardEvent<HTMLInputElement>) => {
    if (e.key === "Escape") {
      e.preventDefault();
      e.stopPropagation();
      if (query) setQuery("");
      else e.currentTarget.blur();
    } else if (e.key === "ArrowDown") {
      e.preventDefault();
      const first = items.find((it) => it.type === "row") ?? items[0];
      if (first) focusItem(keyOf(first));
    }
  };

  // Stable handlers for the memoized rows
  const actions = useLatest({ select, remove, keep, toggleGroup, setFocusKey });
  const rowOpen = useCallback((id: string) => actions.current.select(id), [actions]);
  const rowKeep = useCallback((m: AgentMemory) => actions.current.keep(m), [actions]);
  const rowDrop = useCallback((m: AgentMemory) => actions.current.remove(m, "dontKeep"), [actions]);
  const headToggle = useCallback(
    (key: string) => {
      actions.current.setFocusKey(`g:${key}`);
      actions.current.toggleGroup(key);
    },
    [actions],
  );

  /* ----- Page ----- */

  const tabsLabel = (t: Tab) => (t === "saved" ? l.saved : l.review);
  const listEmpty = !loading && visibleAll.length === 0;
  const tabEmpty = !loading && !listEmpty && !q && groups.length === 0;

  const page = (
    <div ref={pageRef} className={["ui-as-page ui-as-page--full ui-amem", className].filter(Boolean).join(" ")} data-searching={query ? "" : undefined}>
      <style href="ui-agent-memory" precedence="default">
        {css}
      </style>
      <ShellBridge onWorkArea={(wa) => (waRef.current = wa)} />
      <header className="ui-amem-head">
        <h1 className="ui-amem-title" aria-label={loading ? l.memory : `${l.memory} ${savedCount} ${l.saved.toLowerCase()}`}>
          {l.memory}
          {!loading && <span className="ui-amem-title__n ui-amem-num">{whole.format(savedCount)}</span>}
        </h1>
        <div className="ui-amem-tabs" role="tablist" aria-label={l.show}>
          {(["saved", "review"] as Tab[]).map((t) => (
            <button
              key={t}
              type="button"
              role="tab"
              className="ui-amem-tab"
              aria-selected={tab === t}
              aria-controls={`${uid}-tree`}
              tabIndex={tab === t ? 0 : -1}
              onClick={() => setTab(t)}
              onKeyDown={(e) => {
                if (e.key === "ArrowLeft" || e.key === "ArrowRight" || e.key === "Home" || e.key === "End") {
                  e.preventDefault();
                  const next: Tab = e.key === "Home" ? "saved" : e.key === "End" ? "review" : t === "saved" ? "review" : "saved";
                  setTab(next);
                  (e.currentTarget.parentElement?.querySelector(`[data-tab="${next}"]`) as HTMLElement | null)?.focus();
                }
              }}
              data-tab={t}
            >
              {t === "saved" ? (
                l.saved
              ) : (
                <>
                  <span className="ui-amem-tab__long">{l.review}</span>
                  <span className="ui-amem-tab__short">{l.reviewShort}</span>
                  {!loading && reviewCount > 0 && (
                    <span className="ui-amem-badge ui-amem-num">
                      {reviewCount}
                      <span className="ui-amem-sr">
                        , {reviewCount} {l.waiting}
                      </span>
                    </span>
                  )}
                </>
              )}
            </button>
          ))}
        </div>
        <label className="ui-amem-search" data-filled={query ? "" : undefined}>
          <Icon icon={Search01Icon} size={14} />
          <input
            ref={searchRef}
            type="search"
            value={query}
            placeholder={l.search}
            aria-label={l.search}
            aria-controls={`${uid}-tree`}
            onChange={(e) => setQuery(e.target.value)}
            onKeyDown={onSearchKey}
            spellCheck={false}
            autoComplete="off"
          />
        </label>
        <button type="button" className="ui-amem-btn ui-amem-head__new" onClick={openComposer} aria-keyshortcuts="N" title={`${l.remember} (N)`}>
          <Icon icon={PlusSignIcon} size={14} />
          <span className="ui-amem-head__new-label">{l.remember}</span>
        </button>
      </header>

      <div className="ui-amem-scroll">
        {composer.open && !loading && (
          <form
            className="ui-amem-composer"
            onSubmit={(e) => {
              e.preventDefault();
              create();
            }}
          >
            <Icon icon={UserIcon} size={14} />
            <input
              ref={composerRef}
              value={composer.text}
              onChange={(e) => setComposer((c) => ({ ...c, text: e.target.value }))}
              onKeyDown={(e) => {
                if (e.key === "Escape") {
                  e.preventDefault();
                  e.stopPropagation();
                  setComposer({ open: false, text: "" });
                  requestAnimationFrame(() => pageRef.current?.querySelector<HTMLElement>(".ui-amem-head__new")?.focus());
                }
              }}
              placeholder={l.rememberPlaceholder}
              aria-label={l.rememberPlaceholder}
              dir="auto"
              autoComplete="off"
            />
            <ProjectPicker
              value={composer.project}
              projects={projectList}
              toneOf={toneOf}
              l={l}
              compact
              onPick={(p) => {
                setComposer((c) => ({ ...c, project: p }));
                requestAnimationFrame(() => composerRef.current?.focus());
              }}
            />
            <button type="submit" className="ui-amem-btn ui-amem-btn--dark" disabled={!composer.text.trim()}>
              {l.remember}
            </button>
          </form>
        )}

        {loading ? (
          <Loading label={l.loading} className="ui-amem-tree">
            {[5, 3, 2].map((n, g) => (
              <div key={g} className="ui-amem-group">
                <div className="ui-amem-ghead" aria-hidden="true">
                  <Skeleton width={14} height={14} radius={4} />
                  <Skeleton width={[64, 80, 56][g]} height={8} />
                </div>
                {Array.from({ length: n }, (_, i) => (
                  <div key={i} className="ui-amem-row ui-amem-row--skel" aria-hidden="true">
                    <span className="ui-amem-glyph">
                      <Skeleton width={14} height={14} radius={4} />
                    </span>
                    <span className="ui-amem-row__text">
                      <Skeleton width={`${[48, 38, 54, 32, 42, 46, 36, 52, 40, 34][(i + g * 5) % 10]}%`} height={10} />
                    </span>
                    <span className="ui-amem-row__source">
                      <Skeleton width={[56, 72, 48, 64, 56][(i + g) % 5]} height={8} />
                    </span>
                    <span className="ui-amem-row__uses">
                      <Skeleton width={18} height={8} />
                    </span>
                    <span className="ui-amem-row__time">
                      <Skeleton width={20} height={8} />
                    </span>
                  </div>
                ))}
              </div>
            ))}
          </Loading>
        ) : listEmpty ? (
          <div className="ui-amem-empty">
            <EmptyState
              bare
              icon={tab === "review" ? MagicWand01Icon : Brain02Icon}
              title={tab === "review" ? l.reviewEmptyTitle : l.emptyTitle}
              text={tab === "review" ? l.reviewEmptyText : l.emptyText}
              action={tab === "review" ? undefined : { label: l.remember, icon: PlusSignIcon, onClick: openComposer }}
            />
          </div>
        ) : tabEmpty ? (
          <div className="ui-amem-empty">
            <EmptyState
              bare
              icon={tab === "review" ? MagicWand01Icon : Brain02Icon}
              title={tab === "review" ? l.reviewEmptyTitle : l.emptyTitle}
              text={tab === "review" ? l.reviewEmptyText : l.emptyText}
              action={tab === "review" ? undefined : { label: l.remember, icon: PlusSignIcon, onClick: openComposer }}
            />
          </div>
        ) : groups.length === 0 ? (
          <div className="ui-amem-empty">
            <EmptyState bare icon={Search01Icon} title={l.noMatchTitle} text={l.noMatchText} action={{ label: l.clearSearch, onClick: () => setQuery("") }} />
          </div>
        ) : (
          <div ref={treeRef} className="ui-amem-tree" role="tree" id={`${uid}-tree`} aria-label={tabsLabel(tab)} onKeyDown={onTreeKey}>
            {groups.map((g, gi) => {
              const isFolded = folded.has(g.key) && !q;
              return (
                <div key={g.key} className="ui-amem-group" role="none">
                  <GroupHead
                    gkey={g.key}
                    name={g.name}
                    tone={g.tone}
                    about={g.key === ABOUT}
                    count={g.rows.length}
                    folded={isFolded}
                    tabbable={tabbable === `g:${g.key}`}
                    pos={gi + 1}
                    size={groups.length}
                    memoriesWord={(n) => (n === 1 ? "memory" : "memories")}
                    onToggle={headToggle}
                  />
                  <div className="ui-amem-fold" data-folded={isFolded || undefined} role="none">
                    <div className="ui-amem-fold__in" role="none">
                      {!isFolded &&
                        g.rows.map((m, i) => (
                          <MemoryRow
                            key={m.id}
                            m={m}
                            source={sourceCol(m)}
                            uses={m.uses ? `${compact.format(m.uses)}×` : ""}
                            time={m.usedAt != null ? shortAgo(toMs(m.usedAt), now) : ""}
                            label={rowLabel(m, l, now, sourceCol(m))}
                            selected={m.id === selected}
                            tabbable={tabbable === `r:${m.id}`}
                            recall={recalls[m.id] ?? 0}
                            leaving={leaving.has(m.id)}
                            arrived={arrived.has(m.id)}
                            pos={i + 1}
                            size={g.rows.length}
                            l={l}
                            onOpen={rowOpen}
                            onKeep={rowKeep}
                            onDrop={rowDrop}
                          />
                        ))}
                    </div>
                  </div>
                </div>
              );
            })}
          </div>
        )}
      </div>

      {toast && (
        <div className="ui-amem-toast" key={toast.id} role="group" aria-label={toast.text}>
          <Icon icon={Tick02Icon} size={14} />
          <span>{toast.text}</span>
          <button
            type="button"
            onClick={() => {
              toast.undo();
              setToast(null);
            }}
          >
            {l.undo}
          </button>
        </div>
      )}
      <p className="ui-amem-sr" role="status" aria-live="polite">
        {live}
      </p>
    </div>
  );

  /* ----- Memory panel ----- */

  const panel = (
    <div ref={paneRef} className="ui-amem-pane">
      <style href="ui-agent-memory" precedence="default">
        {css}
      </style>
      {loading ? (
        <Loading label={l.loading} className="ui-amem-panel">
          <div className="ui-amem-skel-title">
            <Skeleton width="80%" height={12} />
            <Skeleton width="45%" height={12} />
          </div>
          <div className="ui-amem-props">
            {[30, 46, 32].map((w, i) => (
              <div key={i}>
                <Skeleton width={44} height={8} />
                <Skeleton width={`${w}%`} height={10} />
              </div>
            ))}
          </div>
          <div className="ui-amem-section">
            <Skeleton width={90} height={8} />
            <div className="ui-amem-quote ui-amem-quote--skel">
              <Skeleton width="78%" height={10} />
              <Skeleton width="62%" height={10} />
              <Skeleton width="36%" height={8} />
            </div>
          </div>
          <div className="ui-amem-section">
            <Skeleton width={70} height={8} />
            <div className="ui-amem-card">
              {[0, 1].map((i) => (
                <div key={i} className="ui-amem-use">
                  <Skeleton width={14} height={14} radius={4} />
                  <span className="ui-amem-use__text">
                    <Skeleton width="40%" height={10} />
                    <Skeleton width="58%" height={8} />
                  </span>
                </div>
              ))}
            </div>
          </div>
        </Loading>
      ) : openShown ? (
        <MemoryPanel
          key={openShown.id}
          m={openShown}
          now={now}
          l={l}
          projects={projectList}
          toneOf={toneOf}
          onText={(text) => {
            if (text === openShown.text) return;
            patch(openShown, { text });
            onChange?.({ ...openShown, text });
            announce(l.edited);
          }}
          onProject={(project) => {
            if (project === openShown.project) return;
            patch(openShown, { project });
            onChange?.({ ...openShown, project });
            setFolded((f) => {
              const n = new Set(f);
              n.delete(project ?? ABOUT);
              return n;
            });
            setArrived((s) => new Set(s).add(openShown.id));
            announce(fill(l.moved, { where: project ?? l.everywhere }));
          }}
          onOpenSource={() => openSource(openShown)}
          onForget={() => remove(openShown, "forget")}
          onKeep={() => keep(openShown)}
          onDontKeep={() => remove(openShown, "dontKeep")}
        />
      ) : (
        <div className="ui-amem-pempty">
          <EmptyState bare title={l.nothingOpen} text={l.nothingOpenText} />
        </div>
      )}
    </div>
  );

  return (
    <AppShell
      active="Memory"
      workspace={workspace}
      user={user}
      nav={[
        { label: "Thread", icon: Comment01Icon },
        { label: "Inbox", icon: InboxIcon, count: inboxCount || undefined },
        { label: "Tasks", icon: CheckListIcon },
        { label: "Memory", icon: Brain02Icon },
      ]}
      groups={[{ label: "Workspace", items: [{ label: "Settings", icon: Settings01Icon }] }]}
      sideCards={false}
      onNavigate={onNavigate}
      panel={panel}
      panelTitle={l.memory}
      panelHeading={
        <span className="ui-amem-ptab">
          <Icon icon={Brain02Icon} size={14} />
          <span>{!loading && openShown ? openShown.text : l.memory}</span>
        </span>
      }
    >
      {page}
    </AppShell>
  );
}

/** Reads the shell's work area from inside the page, so a row can open the sheet on a phone */
function ShellBridge({ onWorkArea }: { onWorkArea: (wa: WorkArea | null) => void }) {
  const wa = useShellWorkArea();
  useLayoutEffect(() => {
    onWorkArea(wa);
  });
  return null;
}

function rowLabel(m: AgentMemory, l: Required<MemoryLabels>, now: number, source: string) {
  const from = m.source.kind === "thread" ? l.fromThread : m.source.kind === "decision" ? l.fromDecision : m.source.kind === "told" ? l.fromTold : fill(l.fromFile, { file: source });
  if (m.review) return `${m.text}, ${l.review}, ${from}`;
  const used = m.uses ? `used ${times(m.uses)}` : l.notUsed.toLowerCase();
  const last = m.usedAt != null ? `, last ${ago(toMs(m.usedAt), now)}` : "";
  return `${m.text}, ${from}, ${used}${last}`;
}

/* ---------- Tree rows ---------- */

const GroupHead = memo(function GroupHead({
  gkey,
  name,
  tone,
  about,
  count,
  folded,
  tabbable,
  pos,
  size,
  memoriesWord,
  onToggle,
}: {
  gkey: string;
  name: string;
  tone: string;
  about: boolean;
  count: number;
  folded: boolean;
  tabbable: boolean;
  pos: number;
  size: number;
  memoriesWord: (n: number) => string;
  onToggle: (key: string) => void;
}) {
  return (
    <div
      className="ui-amem-ghead"
      role="treeitem"
      aria-level={1}
      aria-expanded={!folded}
      aria-posinset={pos}
      aria-setsize={size}
      aria-label={`${name}, ${count} ${memoriesWord(count)}`}
      tabIndex={tabbable ? 0 : -1}
      data-key={`g:${gkey}`}
      onClick={() => onToggle(gkey)}
      style={{ ["--ui-amem-tone" as string]: tone }}
    >
      <span className="ui-amem-ghead__icon" aria-hidden="true">
        <Icon icon={about ? UserIcon : Folder01Icon} size={14} />
      </span>
      <span className="ui-amem-ghead__name" dir="auto">
        {name}
      </span>
      <span className="ui-amem-ghead__n ui-amem-num" aria-hidden="true">
        {count}
      </span>
      <span className="ui-amem-ghead__chev" aria-hidden="true">
        <Icon icon={ArrowDown01Icon} size={14} />
      </span>
    </div>
  );
});

type RowProps = {
  m: AgentMemory;
  source: string;
  uses: string;
  time: string;
  label: string;
  selected: boolean;
  tabbable: boolean;
  recall: number;
  leaving: boolean;
  arrived: boolean;
  pos: number;
  size: number;
  l: Required<MemoryLabels>;
  onOpen: (id: string) => void;
  onKeep: (m: AgentMemory) => void;
  onDrop: (m: AgentMemory) => void;
};

/* Memoized: moving through a long list only re-renders the two rows whose focus or selection changes */
const MemoryRow = memo(function MemoryRow({ m, source, uses, time, label, selected, tabbable, recall, leaving, arrived, pos, size, l, onOpen, onKeep, onDrop }: RowProps) {
  return (
    <div className="ui-amem-rowwrap" data-leaving={leaving || undefined} data-arrived={arrived || undefined} role="none">
      <div
        className="ui-amem-row"
        role="treeitem"
        aria-level={2}
        aria-selected={selected}
        aria-posinset={pos}
        aria-setsize={size}
        aria-label={label}
        tabIndex={tabbable ? 0 : -1}
        data-key={`r:${m.id}`}
        data-selected={selected || undefined}
        data-review={m.review || undefined}
        onClick={() => onOpen(m.id)}
      >
        {recall > 0 && <span key={`s${recall}`} className="ui-amem-sheen" aria-hidden="true" />}
        <span key={`g${recall}`} className="ui-amem-glyph" data-warm={recall > 0 || undefined} aria-hidden="true">
          <Icon icon={m.review ? MagicWand01Icon : SOURCE_ICON[m.source.kind]} size={14} />
        </span>
        <span className="ui-amem-row__text" dir="auto" aria-hidden="true" data-full={m.text} onPointerEnter={showTitleIfCut}>
          {m.text}
        </span>
        {m.review ? (
          <span className="ui-amem-row__review" aria-hidden="true">
            <button
              type="button"
              tabIndex={-1}
              className="ui-amem-textbtn"
              onClick={(e) => {
                e.stopPropagation();
                onDrop(m);
              }}
            >
              {l.dontKeep}
            </button>
            <button
              type="button"
              tabIndex={-1}
              className="ui-amem-btn ui-amem-btn--sm"
              onClick={(e) => {
                e.stopPropagation();
                onKeep(m);
              }}
            >
              {l.keep}
            </button>
          </span>
        ) : (
          <>
            <span className="ui-amem-row__source" aria-hidden="true" title={source}>
              {source}
            </span>
            <span className="ui-amem-row__uses ui-amem-num" aria-hidden="true" data-hot={recall > 0 || undefined} key={`u${recall}`}>
              <span className="ui-amem-tick" data-tick={recall > 0 || undefined}>
                {uses}
              </span>
            </span>
            <span className="ui-amem-row__time ui-amem-num" aria-hidden="true" data-hot={recall > 0 || undefined} key={`t${recall}`}>
              {time}
            </span>
          </>
        )}
      </div>
    </div>
  );
});

/** Long text ends in '…' – the full text shows in a tooltip, only when it is actually cut */
function showTitleIfCut(e: ReactPointerEvent<HTMLElement>) {
  const el = e.currentTarget;
  if (el.scrollWidth > el.clientWidth + 1 || el.scrollHeight > el.clientHeight + 1) el.title = el.dataset.full ?? "";
  else el.removeAttribute("title");
}

/* ---------- Applies to ---------- */

function ProjectPicker({
  value,
  projects,
  toneOf,
  l,
  compact: small,
  onPick,
}: {
  value?: string;
  projects: string[];
  toneOf: (p?: string) => string;
  l: Required<MemoryLabels>;
  compact?: boolean;
  onPick: (project: string | undefined) => void;
}) {
  const [anchor, setAnchor] = useState<HTMLElement | null>(null);
  const [focus, setFocus] = useState<"first" | "menu">("first");
  const items: ShellMenuItem[] = [
    { label: l.everywhere, icon: Brain02Icon, checked: !value, onSelect: () => onPick(undefined) },
    ...projects.map((p, i) => ({ label: p, icon: Folder01Icon, checked: value === p, divider: i === 0, onSelect: () => onPick(p) })),
  ];
  return (
    <>
      <button
        type="button"
        className="ui-amem-picker"
        data-compact={small || undefined}
        aria-haspopup="menu"
        aria-expanded={!!anchor}
        aria-label={`${l.appliesTo}: ${value ?? l.everywhere}`}
        style={{ ["--ui-amem-tone" as string]: value ? toneOf(value) : "currentColor" }}
        onPointerDown={() => setFocus("menu")}
        onKeyDown={() => setFocus("first")}
        onClick={(e) => setAnchor((a) => (a ? null : e.currentTarget))}
      >
        <span className="ui-amem-picker__icon" data-everywhere={!value || undefined}>
          <Icon icon={value ? Folder01Icon : Brain02Icon} size={14} />
        </span>
        <span className="ui-amem-picker__name" dir="auto">
          {value ?? l.everywhere}
        </span>
        <Icon icon={ArrowDown01Icon} size={12} />
      </button>
      <ShellMenu items={items} anchor={anchor} focus={focus} label={l.appliesTo} header={<span className="ui-amem-menuhead">{l.appliesTo}</span>} onClose={() => setAnchor(null)} />
    </>
  );
}

/* ---------- Memory panel ---------- */

function MemoryPanel({
  m,
  now,
  l,
  projects,
  toneOf,
  onText,
  onProject,
  onOpenSource,
  onForget,
  onKeep,
  onDontKeep,
}: {
  m: AgentMemory;
  now: number;
  l: Required<MemoryLabels>;
  projects: string[];
  toneOf: (p?: string) => string;
  onText: (text: string) => void;
  onProject: (project: string | undefined) => void;
  onOpenSource: () => void;
  onForget: () => void;
  onKeep: () => void;
  onDontKeep: () => void;
}) {
  const [draft, setDraft] = useState(m.text);
  const editing = useRef(false);
  useEffect(() => {
    if (!editing.current) setDraft(m.text);
  }, [m.text]);
  const save = () => {
    const t = draft.replace(/\s+/g, " ").trim();
    if (t) onText(t);
    else setDraft(m.text);
  };
  const src = m.source;
  const srcAt = toMs(src.at);
  const learned = src.kind === "thread" ? l.fromThread : src.kind === "decision" ? l.fromDecision : src.kind === "told" ? l.fromTold : fill(l.fromFile, { file: src.file ?? "" });
  const by = src.kind === "thread" ? l.byThread : src.kind === "decision" ? l.byDecision : src.kind === "told" ? l.byTold : (src.file ?? "");
  const canOpen = src.kind !== "told";
  const used = m.usedIn ?? [];
  return (
    <section className="ui-amem-panel" aria-label={`${l.memory}: ${m.text}`}>
      {m.review && (
        <p className="ui-amem-note">
          <Icon icon={MagicWand01Icon} size={14} />
          <span>{l.reviewNote}</span>
        </p>
      )}
      <textarea
        className="ui-amem-ptitle"
        value={draft}
        rows={1}
        dir="auto"
        aria-label={l.whatItRemembers}
        spellCheck
        onFocus={() => (editing.current = true)}
        onChange={(e) => setDraft(e.target.value.replace(/\n/g, " "))}
        onBlur={() => {
          editing.current = false;
          save();
        }}
        onKeyDown={(e) => {
          if (e.key === "Enter") {
            e.preventDefault();
            save();
            e.currentTarget.blur();
          } else if (e.key === "Escape") {
            e.preventDefault();
            e.stopPropagation();
            setDraft(m.text);
            editing.current = false;
            const el = e.currentTarget;
            requestAnimationFrame(() => el.blur());
          }
        }}
      />

      <dl className="ui-amem-props">
        <div>
          <dt>{l.appliesTo}</dt>
          <dd>
            <ProjectPicker value={m.project} projects={projects} toneOf={toneOf} l={l} onPick={onProject} />
          </dd>
        </div>
        <div>
          <dt>{l.learned}</dt>
          <dd>
            <Icon icon={SOURCE_ICON[src.kind]} size={14} />
            <span dir="auto" className="ui-amem-ellipsis">
              {learned}
            </span>
            {Number.isFinite(srcAt) && <span className="ui-amem-faint">· {ago(srcAt, now)}</span>}
          </dd>
        </div>
        {!m.review && (
          <div>
            <dt>{l.used}</dt>
            <dd>
              {m.uses ? (
                <>
                  <span className="ui-amem-num">{times(m.uses)}</span>
                  {m.usedAt != null && <span className="ui-amem-faint">· last {ago(toMs(m.usedAt), now)}</span>}
                </>
              ) : (
                <span>{l.notUsed}</span>
              )}
            </dd>
          </div>
        )}
      </dl>

      <section className="ui-amem-section" aria-labelledby={`${m.id}-from`}>
        <h3 className="ui-amem-label" id={`${m.id}-from`}>
          {l.cameFrom}
        </h3>
        <figure className="ui-amem-quote">
          {src.question && (
            <p className="ui-amem-quote__q" dir="auto">
              {src.question}
            </p>
          )}
          {src.quote && (
            <blockquote dir="auto" data-full={src.quote}>
              {src.quote}
            </blockquote>
          )}
          <figcaption>
            <Icon icon={SOURCE_ICON[src.kind]} size={13} />
            <span dir="auto" className="ui-amem-ellipsis">
              {by}
            </span>
            {Number.isFinite(srcAt) && <span className="ui-amem-faint">· {ago(srcAt, now)}</span>}
            {canOpen && (
              <button type="button" className="ui-amem-link" onClick={onOpenSource}>
                {l.open}
                <Icon icon={ArrowRight01Icon} size={12} />
              </button>
            )}
          </figcaption>
        </figure>
      </section>

      {!m.review && (
        <section className="ui-amem-section" aria-labelledby={`${m.id}-used`}>
          <h3 className="ui-amem-label" id={`${m.id}-used`}>
            {l.usedWhere}
            {used.length > 0 && <span className="ui-amem-label__n ui-amem-num">{used.length}</span>}
          </h3>
          {used.length > 0 ? (
            <ul className="ui-amem-card ui-amem-uses">
              {used.map((u, i) => (
                <li key={`${u.task}-${toMs(u.at)}-${i}`} className="ui-amem-use" data-fresh={now - toMs(u.at) < 4000 || undefined}>
                  <Icon icon={CheckListIcon} size={14} />
                  <span className="ui-amem-use__text">
                    <span className="ui-amem-use__task" dir="auto">
                      {u.task}
                    </span>
                    <span className="ui-amem-use__how" dir="auto">
                      {u.how} · {ago(toMs(u.at), now)}
                    </span>
                  </span>
                </li>
              ))}
            </ul>
          ) : (
            <p className="ui-amem-faint">{l.notUsed}</p>
          )}
        </section>
      )}

      {m.review ? (
        <div className="ui-amem-decide">
          <button type="button" className="ui-amem-textbtn ui-amem-textbtn--lg" onClick={onDontKeep}>
            {l.dontKeep}
          </button>
          <button type="button" className="ui-amem-btn ui-amem-btn--dark" onClick={onKeep}>
            <Icon icon={Tick02Icon} size={14} />
            {l.keep}
          </button>
        </div>
      ) : (
        <div>
          <button type="button" className="ui-amem-forget" onClick={onForget} aria-keyshortcuts="Delete">
            <Icon icon={Delete02Icon} size={14} />
            {l.forget}
          </button>
        </div>
      )}
    </section>
  );
}

const Icon = ({ icon, size = 14 }: { icon: IconSvgElement; size?: number }) => (
  <HugeiconsIcon icon={icon} size={size} strokeWidth={1.5} color="currentColor" aria-hidden="true" focusable="false" className="ui-amem-icon" />
);

/* ---------- Styles ---------- */

const css = /* css */ `
/* Colors and motion as variables – override them on .ui-amem */
.ui-amem, .ui-amem-pane {
  --ui-amem-ink: var(--aui-ink, rgba(0, 0, 0, 0.88));
  --ui-amem-text: var(--aui-text, rgba(0, 0, 0, 0.61));
  --ui-amem-muted: var(--aui-muted, rgba(0, 0, 0, 0.45));
  --ui-amem-faint: var(--aui-placeholder, rgba(0, 0, 0, 0.27));
  --ui-amem-line: var(--aui-border, rgba(0, 0, 0, 0.06));
  --ui-amem-wash: var(--aui-subtle, rgba(0, 0, 0, 0.04));
  --ui-amem-hover: rgba(0, 0, 0, 0.03);
  --ui-amem-quote-bg: rgba(0, 0, 0, 0.03);
  --ui-amem-card: var(--aui-surface, #ffffff);
  --ui-amem-recall: ${VIOLET};
  --ui-amem-amber: #b25e00;
  --ui-amem-amber-bg: rgba(255, 156, 0, 0.16);
  --ui-amem-danger: var(--aui-danger, #d93036);
  --ui-amem-danger-bg: rgba(229, 72, 77, 0.08);
  --ui-amem-solid: var(--aui-primary, rgba(0, 0, 0, 0.88));
  --ui-amem-solid-hover: rgba(0, 0, 0, 0.78);
  --ui-amem-on-solid: var(--aui-on-primary, #ffffff);
  --ui-amem-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 2px rgba(0, 0, 0, 0.05);
  --ui-amem-shadow-hover: 0 0 0 0.5px rgba(0, 0, 0, 0.12), 0 1px 3px rgba(0, 0, 0, 0.07);
  --ui-amem-card-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08), 0 1px 2px rgba(0, 0, 0, 0.03);
  --ui-amem-toast: rgba(24, 24, 27, 0.94);
  --ui-amem-on-toast: #ffffff;
  --ui-amem-focus: var(--aui-focus, rgba(0, 96, 226, 0.7));
  --ui-amem-ease: var(--aui-ease, cubic-bezier(0.22, 1, 0.36, 1));
  box-sizing: border-box;
  font-family: var(--aui-font, "Inter", "InterVariable", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif);
  font-size: 13px;
  line-height: 20px;
  color: var(--ui-amem-text);
  text-align: left;
  -webkit-font-smoothing: antialiased;
}
:where(.dark, [data-theme="dark"]) :is(.ui-amem, .ui-amem-pane) {
  --ui-amem-ink: var(--aui-ink, rgba(255, 255, 255, 0.9));
  --ui-amem-text: var(--aui-text, rgba(255, 255, 255, 0.62));
  --ui-amem-muted: var(--aui-muted, rgba(255, 255, 255, 0.46));
  --ui-amem-faint: var(--aui-placeholder, rgba(255, 255, 255, 0.28));
  --ui-amem-line: var(--aui-border, rgba(255, 255, 255, 0.07));
  --ui-amem-wash: var(--aui-subtle, rgba(255, 255, 255, 0.055));
  --ui-amem-hover: rgba(255, 255, 255, 0.035);
  --ui-amem-quote-bg: rgba(255, 255, 255, 0.035);
  --ui-amem-card: transparent;
  --ui-amem-recall: #b77cf5;
  --ui-amem-amber: #f0a73a;
  --ui-amem-amber-bg: rgba(255, 156, 0, 0.16);
  --ui-amem-danger: #ff6369;
  --ui-amem-danger-bg: rgba(229, 72, 77, 0.14);
  --ui-amem-solid: var(--aui-primary, rgba(255, 255, 255, 0.9));
  --ui-amem-solid-hover: rgba(255, 255, 255, 0.8);
  --ui-amem-on-solid: var(--aui-on-primary, #161618);
  --ui-amem-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.1), 0 1px 2px rgba(0, 0, 0, 0.4);
  --ui-amem-shadow-hover: 0 0 0 0.5px rgba(255, 255, 255, 0.16), 0 1px 2px rgba(0, 0, 0, 0.4);
  --ui-amem-card-shadow: 0 0 0 0.5px rgba(255, 255, 255, 0.09);
  --ui-amem-toast: rgba(246, 246, 247, 0.96);
  --ui-amem-on-toast: #161618;
  --ui-amem-focus: var(--aui-focus, rgba(77, 141, 255, 0.8));
}
.ui-amem *, .ui-amem *::before, .ui-amem *::after,
.ui-amem-pane *, .ui-amem-pane *::before, .ui-amem-pane *::after { box-sizing: border-box; }
:where(.ui-amem, .ui-amem-pane) button { margin: 0; padding: 0; border: 0; background: none; font: inherit; color: inherit; cursor: pointer; -webkit-tap-highlight-color: transparent; }
:where(.ui-amem, .ui-amem-pane) :is(h1, h2, h3, p, ul, dl, dd, blockquote, figure) { margin: 0; padding: 0; }
:where(.ui-amem, .ui-amem-pane) svg { display: block; flex: none; }
:where(.ui-amem, .ui-amem-pane) button:focus-visible { outline: 2px solid var(--ui-amem-focus); outline-offset: 1px; }
.ui-amem-num { font-variant-numeric: tabular-nums; }
.ui-amem-faint { color: var(--ui-amem-faint); white-space: nowrap; }
.ui-amem-ellipsis { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-amem-sr { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); white-space: nowrap; }

/* ---------- Page ---------- */

.ui-amem { position: relative; display: flex; flex-direction: column; width: 100%; height: 100%; min-height: 0; container: amem / inline-size; }
.ui-amem-head {
  display: flex;
  align-items: center;
  gap: 12px;
  flex: none;
  /* Clear of the shell's corner buttons, on their centerline */
  height: calc(48px + var(--ui-as-reserve-start, 0px) / 12);
  padding: calc(var(--ui-as-reserve-start, 0px) / 12) max(12px, calc(var(--ui-as-reserve-end, 0px) + 4px)) 0 max(20px, calc(var(--ui-as-reserve-start, 0px) + 4px));
  border-bottom: 0.5px solid var(--ui-amem-line);
}
.ui-amem-title { display: flex; align-items: baseline; gap: 8px; flex: none; font-size: 13px; font-weight: 500; line-height: 20px; color: var(--ui-amem-ink); }
.ui-amem-title__n { font-weight: 400; color: var(--ui-amem-faint); }
.ui-amem-tabs { display: flex; align-items: center; gap: 2px; min-width: 0; }
.ui-amem-tab {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  flex: none;
  height: 28px;
  padding: 0 8px;
  border-radius: 6px;
  color: var(--ui-amem-muted);
  white-space: nowrap;
  transition: background-color 140ms ease, color 140ms ease;
}
.ui-amem-tab:hover { color: var(--ui-amem-ink); }
.ui-amem-tab[aria-selected="true"] { background: var(--ui-amem-wash); color: var(--ui-amem-ink); }
:where(.ui-amem) .ui-amem-tab:focus-visible { outline-offset: -2px; }
.ui-amem-tab__short { display: none; }
.ui-amem-badge {
  display: inline-flex;
  align-items: center;
  height: 18px;
  min-width: 18px;
  justify-content: center;
  padding: 0 5px;
  border-radius: 4px;
  background: var(--ui-amem-amber-bg);
  font-size: 11px;
  font-weight: 500;
  line-height: 18px;
  color: var(--ui-amem-amber);
}

.ui-amem-search {
  display: flex;
  align-items: center;
  gap: 6px;
  flex: 0 1 220px;
  min-width: 0;
  height: 28px;
  margin-left: auto;
  padding: 0 8px;
  border-radius: 6px;
  background: var(--ui-amem-wash);
  color: var(--ui-amem-faint);
  cursor: text;
  transition: background-color 140ms ease, box-shadow 140ms ease;
}
.ui-amem-search input { flex: 1; min-width: 0; height: 100%; margin: 0; padding: 0; border: 0; outline: none; background: none; font: inherit; color: var(--ui-amem-ink); }
.ui-amem-search input::placeholder { color: var(--ui-amem-faint); }
.ui-amem-search input::-webkit-search-cancel-button { display: none; }
.ui-amem-search:focus-within { background: var(--aui-surface, #ffffff); box-shadow: inset 0 0 0 1px var(--ui-amem-line), 0 0 0 0.5px rgba(0, 0, 0, 0.1), 0 1px 2px rgba(0, 0, 0, 0.04); color: var(--ui-amem-muted); }
:where(.dark, [data-theme="dark"]) .ui-amem-search:focus-within { background: rgba(255, 255, 255, 0.04); box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.14); }

/* Buttons */
.ui-amem-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 6px;
  flex: none;
  height: 28px;
  padding: 0 10px 0 8px;
  border-radius: 6px;
  white-space: nowrap;
  font-size: 13px;
  font-weight: 500;
  transition: background-color 140ms ease, box-shadow 140ms ease, transform 160ms var(--ui-amem-ease), opacity 140ms ease;
}
:where(.ui-amem, .ui-amem-pane) .ui-amem-btn { background: var(--aui-surface, #ffffff); box-shadow: var(--ui-amem-shadow); color: var(--ui-amem-ink); }
:where(.dark, [data-theme="dark"]) :where(.ui-amem, .ui-amem-pane) .ui-amem-btn { background: rgba(255, 255, 255, 0.04); }
.ui-amem-btn .ui-amem-icon { color: var(--ui-amem-muted); }
.ui-amem-btn:hover { box-shadow: var(--ui-amem-shadow-hover); }
.ui-amem-btn:active { transform: scale(0.97); }
.ui-amem-btn--sm { height: 26px; padding: 0 8px; font-size: 12.5px; }
:where(.ui-amem, .ui-amem-pane) .ui-amem-btn--dark { padding: 0 10px; background: var(--ui-amem-solid); box-shadow: none; color: var(--ui-amem-on-solid); }
.ui-amem-btn--dark .ui-amem-icon { color: inherit; }
.ui-amem-btn--dark:hover { background: var(--ui-amem-solid-hover); box-shadow: none; }
.ui-amem-btn--dark:disabled { opacity: 0.35; cursor: default; transform: none; }
.ui-amem-textbtn { height: 26px; padding: 0 6px; border-radius: 6px; font-size: 12.5px; font-weight: 500; color: var(--ui-amem-text); transition: background-color 140ms ease, color 140ms ease; }
.ui-amem-textbtn:hover { background: var(--ui-amem-wash); color: var(--ui-amem-ink); }
.ui-amem-textbtn--lg { height: 28px; padding: 0 10px; font-size: 13px; }

/* Remember: one line at the top of the list */
.ui-amem-scroll { position: relative; flex: 1; min-height: 0; overflow-y: auto; overscroll-behavior: contain; }
.ui-amem-composer {
  display: flex;
  align-items: center;
  gap: 10px;
  margin: 8px 8px 0;
  height: 48px;
  padding: 0 10px 0 12px;
  border-radius: 10px;
  background: var(--aui-surface, #ffffff);
  box-shadow: var(--ui-amem-card-shadow), 0 2px 8px rgba(0, 0, 0, 0.04);
  color: var(--ui-amem-muted);
  animation: ui-amem-in 320ms var(--ui-amem-ease);
}
:where(.dark, [data-theme="dark"]) .ui-amem-composer { background: rgba(255, 255, 255, 0.04); box-shadow: inset 0 0 0 1px rgba(255, 255, 255, 0.1); }
.ui-amem-composer input { flex: 1; min-width: 0; height: 100%; margin: 0; padding: 0; border: 0; outline: none; background: none; font: inherit; color: var(--ui-amem-ink); }
.ui-amem-composer input::placeholder { color: var(--ui-amem-faint); }

/* The tree */
.ui-amem-tree { padding: 8px 8px 72px; }
.ui-amem-group + .ui-amem-group { margin-top: 12px; }
.ui-amem-ghead {
  position: sticky;
  top: 0;
  z-index: 1;
  display: flex;
  align-items: center;
  gap: 8px;
  height: 34px;
  padding: 0 8px 0 12px;
  border-radius: 10px;
  background: color-mix(in srgb, var(--aui-surface, #ffffff) 96%, #000000);
  cursor: pointer;
  user-select: none;
  outline: none;
}
:where(.dark, [data-theme="dark"]) .ui-amem-ghead { background: color-mix(in srgb, var(--aui-surface, #141416) 95%, #ffffff); }
.ui-amem-ghead:focus-visible { box-shadow: inset 0 0 0 2px var(--ui-amem-focus); }
.ui-amem-ghead__icon { display: grid; place-items: center; color: var(--ui-amem-tone); }
.ui-amem-ghead__name { font-size: 12.5px; font-weight: 500; color: var(--ui-amem-ink); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ui-amem-ghead__n {
  display: inline-flex;
  align-items: center;
  height: 18px;
  padding: 0 5px;
  border-radius: 6px;
  background: var(--aui-surface, #ffffff);
  box-shadow: 0 0 0 0.5px rgba(0, 0, 0, 0.08);
  font-size: 11.5px;
  line-height: 18px;
  color: var(--ui-amem-muted);
}
:where(.dark, [data-theme="dark"]) .ui-amem-ghead__n { background: rgba(255, 255, 255, 0.06); box-shadow: none; }
.ui-amem-ghead__chev { display: grid; place-items: center; width: 20px; margin-left: auto; color: var(--ui-amem-faint); transition: transform 220ms var(--ui-amem-ease); }
.ui-amem-ghead[aria-expanded="false"] .ui-amem-ghead__chev { transform: rotate(-90deg); }
.ui-amem-ghead:hover .ui-amem-ghead__chev { color: var(--ui-amem-muted); }

.ui-amem-fold { display: grid; grid-template-rows: 1fr; transition: grid-template-rows 280ms var(--ui-amem-ease); }
.ui-amem-fold[data-folded] { grid-template-rows: 0fr; }
.ui-amem-fold__in { min-height: 0; overflow: hidden; padding-top: 6px; }
.ui-amem-fold[data-folded] .ui-amem-fold__in { padding-top: 0; }

/* A forgotten row folds away to the side; a new one glides in at the top of its group */
.ui-amem-rowwrap { display: grid; grid-template-rows: 1fr; transition: grid-template-rows 320ms var(--ui-amem-ease) 60ms; }
.ui-amem-rowwrap > .ui-amem-row { min-height: 0; }
.ui-amem-rowwrap[data-leaving] { grid-template-rows: 0fr; }
.ui-amem-rowwrap[data-leaving] > .ui-amem-row { opacity: 0; transform: translateX(-28px); transition: opacity 240ms ease, transform 300ms var(--ui-amem-ease); }
.ui-amem-rowwrap[data-arrived] > .ui-amem-row { animation: ui-amem-glide 460ms var(--ui-amem-ease); }

.ui-amem-row {
  position: relative;
  display: flex;
  align-items: center;
  gap: 12px;
  height: 40px;
  margin-bottom: 2px;
  padding: 0 12px;
  overflow: hidden;
  border-radius: 8px;
  cursor: pointer;
  outline: none;
  transition: background-color 140ms ease;
}
.ui-amem-row:hover { background: var(--ui-amem-hover); }
.ui-amem-row[data-selected] { background: var(--ui-amem-wash); }
.ui-amem-row:focus-visible { box-shadow: inset 0 0 0 2px var(--ui-amem-focus); }
.ui-amem-glyph { position: relative; display: grid; place-items: center; width: 16px; flex: none; color: var(--ui-amem-muted); }
.ui-amem-glyph[data-warm] { animation: ui-amem-warm 1800ms ease both; }
.ui-amem-row__text { position: relative; flex: 1; min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: var(--ui-amem-ink); }
.ui-amem-row[data-review] .ui-amem-row__text { color: var(--ui-amem-text); }
.ui-amem-row__source { position: relative; flex: none; width: 92px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; text-align: right; font-size: 12px; color: var(--ui-amem-faint); }
.ui-amem-row__uses { position: relative; display: flex; justify-content: flex-end; flex: none; width: 46px; overflow: hidden; font-size: 12px; color: var(--ui-amem-faint); }
.ui-amem-row__time { position: relative; flex: none; width: 28px; text-align: right; font-size: 12px; color: var(--ui-amem-muted); white-space: nowrap; }
.ui-amem-row__uses[data-hot], .ui-amem-row__time[data-hot] { animation: ui-amem-hot 2200ms ease both; }
.ui-amem-tick { display: inline-block; }
.ui-amem-tick[data-tick] { animation: ui-amem-tick 380ms var(--ui-amem-ease) 260ms both; }
.ui-amem-row__review { position: relative; display: flex; align-items: center; gap: 4px; flex: none; margin-right: -4px; }
.ui-amem-row--skel { cursor: default; }
.ui-amem-row--skel .ui-amem-row__text { display: flex; }

/* The recall: a soft sheen with a glowing leading edge runs through the row */
.ui-amem-sheen { position: absolute; inset: 0; z-index: 0; overflow: hidden; border-radius: inherit; pointer-events: none; }
.ui-amem-sheen::before {
  content: "";
  position: absolute;
  top: 0;
  bottom: 0;
  left: 0;
  width: 55%;
  background: linear-gradient(90deg, transparent 0%, color-mix(in srgb, var(--ui-amem-recall) 7%, transparent) 45%, color-mix(in srgb, var(--ui-amem-recall) 20%, transparent) 92%, color-mix(in srgb, var(--ui-amem-recall) 42%, transparent) 99%, transparent 100%);
  transform: translateX(-100%);
  animation: ui-amem-sweep 1250ms cubic-bezier(0.45, 0, 0.2, 1) forwards;
}
.ui-amem-sheen::after {
  content: "";
  position: absolute;
  inset: 0;
  background: color-mix(in srgb, var(--ui-amem-recall) 6%, transparent);
  opacity: 0;
  animation: ui-amem-glow 2000ms ease forwards;
}

.ui-amem-toast {
  position: absolute;
  left: 50%;
  bottom: 16px;
  z-index: 5;
  display: flex;
  align-items: center;
  gap: 8px;
  height: 36px;
  padding: 0 6px 0 12px;
  border-radius: 8px;
  background: var(--ui-amem-toast);
  box-shadow: 0 8px 24px rgba(0, 0, 0, 0.18), 0 2px 6px rgba(0, 0, 0, 0.12);
  color: var(--ui-amem-on-toast);
  white-space: nowrap;
  translate: -50% 0;
  animation: ui-amem-toast 340ms var(--ui-amem-ease);
}
.ui-amem-toast .ui-amem-icon { opacity: 0.7; }
.ui-amem-toast button { height: 26px; margin-left: 4px; padding: 0 8px; border-radius: 6px; font-weight: 500; }
.ui-amem-toast button:hover { background: color-mix(in srgb, currentColor 12%, transparent); }

.ui-amem-empty { display: grid; place-items: center; height: 100%; min-height: 320px; padding: 24px; }

/* ---------- Memory panel ---------- */

.ui-amem-pane { position: relative; width: 100%; min-height: 100%; padding: 16px 14px 14px; }
/* The panel's tab: this screen's own glyph and the open item's name */
.ui-amem-ptab { display: inline-flex; align-items: center; gap: 6px; min-width: 0; max-width: 100%; }
.ui-amem-ptab > span:last-child { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
.ui-amem-ptab > .ui-amem-icon { flex: none; color: var(--ui-as-muted, rgba(0, 0, 0, 0.45)); }
.ui-amem-panel { display: flex; flex-direction: column; gap: 20px; padding: 4px 4px 16px; }
.ui-amem-note { display: flex; align-items: flex-start; gap: 8px; font-size: 12px; line-height: 16px; color: var(--ui-amem-muted); }
.ui-amem-note .ui-amem-icon { margin-top: 1px; }
.ui-amem-note + .ui-amem-ptitle { margin-top: -4px; }
.ui-amem-ptitle {
  display: block;
  width: calc(100% + 8px);
  margin: -2px -4px;
  padding: 2px 4px;
  border: 0;
  border-radius: 6px;
  outline: none;
  resize: none;
  overflow: hidden;
  field-sizing: content;
  min-height: 26px;
  background: transparent;
  font: inherit;
  font-size: 15px;
  font-weight: 500;
  line-height: 22px;
  color: var(--ui-amem-ink);
  transition: background-color 140ms ease, box-shadow 140ms ease;
}
.ui-amem-ptitle:hover { background: var(--ui-amem-hover); }
/* No ring on text – the caret and a firmer edge say it */
.ui-amem-ptitle:focus { background: transparent; box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--ui-amem-ink) 16%, transparent); }
.ui-amem-skel-title { display: flex; flex-direction: column; gap: 10px; padding: 4px 0; }

.ui-amem-props { display: flex; flex-direction: column; gap: 2px; }
.ui-amem-props > div { display: flex; align-items: center; min-height: 30px; }
.ui-amem-props dt { flex: none; width: 84px; font-size: 12px; color: var(--ui-amem-muted); }
.ui-amem-props dd { display: flex; align-items: center; gap: 6px; flex: 1; min-width: 0; color: var(--ui-amem-ink); }
.ui-amem-props dd > .ui-amem-icon { color: var(--ui-amem-muted); }

.ui-amem-picker {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  height: 28px;
  max-width: 100%;
  margin-left: -8px;
  padding: 0 8px;
  border-radius: 6px;
  color: var(--ui-amem-ink);
  transition: background-color 140ms ease;
}
.ui-amem-picker:hover, .ui-amem-picker[aria-expanded="true"] { background: var(--ui-amem-wash); }
.ui-amem-picker > .ui-amem-icon:last-child { color: var(--ui-amem-muted); }
.ui-amem-picker__icon { display: grid; place-items: center; color: var(--ui-amem-tone); }
.ui-amem-picker__icon[data-everywhere] { color: var(--ui-amem-muted); }
.ui-amem-picker__name { min-width: 0; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; font-weight: 500; }
.ui-amem-picker[data-compact] { margin-left: 0; color: var(--ui-amem-text); }
.ui-amem-picker[data-compact] .ui-amem-picker__name { font-weight: 400; max-width: 140px; }
.ui-amem-menuhead { display: block; padding: 2px 4px; font-size: 12px; color: var(--ui-amem-muted, rgba(0, 0, 0, 0.45)); }

.ui-amem-section { display: flex; flex-direction: column; gap: 8px; }
.ui-amem-label { display: flex; align-items: baseline; gap: 6px; font-size: 12px; font-weight: 500; line-height: 16px; color: var(--ui-amem-muted); }
.ui-amem-label__n { font-weight: 400; color: var(--ui-amem-faint); }
.ui-amem-quote { display: flex; flex-direction: column; gap: 6px; margin: 0 -10px; padding: 10px; border-radius: 10px; background: var(--ui-amem-quote-bg); }
.ui-amem-quote--skel { gap: 10px; padding: 14px 10px; }
.ui-amem-quote__q { font-size: 12px; line-height: 16px; color: var(--ui-amem-muted); overflow-wrap: anywhere; }
.ui-amem-quote blockquote { padding-left: 10px; border-left: 2px solid var(--ui-amem-line); color: var(--ui-amem-ink); overflow-wrap: anywhere; }
:where(.dark, [data-theme="dark"]) .ui-amem-quote blockquote { border-left-color: rgba(255, 255, 255, 0.14); }
.ui-amem-quote figcaption { display: flex; align-items: center; gap: 6px; min-height: 24px; font-size: 12px; color: var(--ui-amem-muted); }
.ui-amem-link {
  display: inline-flex;
  align-items: center;
  gap: 2px;
  height: 24px;
  margin-left: auto;
  margin-right: -4px;
  padding: 0 4px 0 6px;
  border-radius: 6px;
  font-size: 12px;
  color: var(--ui-amem-muted);
  transition: background-color 140ms ease, color 140ms ease;
}
.ui-amem-link:hover { background: var(--ui-amem-wash); color: var(--ui-amem-ink); }

.ui-amem-card { list-style: none; margin: 0 -10px; padding: 0 10px; border-radius: 10px; background: var(--ui-amem-card); box-shadow: var(--ui-amem-card-shadow); }
.ui-amem-use { display: flex; align-items: center; gap: 10px; min-height: 52px; padding: 8px 0; color: var(--ui-amem-muted); }
.ui-amem-use + .ui-amem-use { border-top: 0.5px solid var(--ui-amem-line); }
.ui-amem-use[data-fresh] { animation: ui-amem-in 420ms var(--ui-amem-ease); }
.ui-amem-use__text { display: flex; flex-direction: column; gap: 2px; flex: 1; min-width: 0; }
.ui-amem-use__task { color: var(--ui-amem-ink); overflow-wrap: anywhere; }
.ui-amem-use__how { font-size: 12px; line-height: 16px; color: var(--ui-amem-muted); overflow-wrap: anywhere; }

.ui-amem-forget { display: inline-flex; align-items: center; gap: 6px; height: 28px; margin-left: -8px; padding: 0 10px 0 8px; border-radius: 6px; color: var(--ui-amem-text); transition: background-color 140ms ease, color 140ms ease; }
.ui-amem-forget:hover { background: var(--ui-amem-danger-bg); color: var(--ui-amem-danger); }
.ui-amem-decide { display: flex; justify-content: flex-end; align-items: center; gap: 6px; }
.ui-amem-pempty { display: grid; place-items: center; height: 100%; min-height: 280px; padding: 24px; }

@keyframes ui-amem-sweep { 70% { opacity: 1; } to { transform: translateX(182%); opacity: 0.2; } }
@keyframes ui-amem-glow { 15% { opacity: 1; } 55% { opacity: 1; } to { opacity: 0; } }
@keyframes ui-amem-warm { 0% { color: var(--ui-amem-muted); } 18%, 62% { color: var(--ui-amem-recall); transform: scale(1.12); } 100% { color: var(--ui-amem-muted); transform: none; } }
@keyframes ui-amem-hot { 0%, 72% { color: var(--ui-amem-ink); font-weight: 500; } }
@keyframes ui-amem-tick { from { opacity: 0; transform: translateY(70%); } }
@keyframes ui-amem-glide { from { opacity: 0; transform: translateY(-10px); } }
@keyframes ui-amem-in { from { opacity: 0; transform: translateY(3px); } }
@keyframes ui-amem-toast { from { opacity: 0; translate: -50% 8px; } }

/* ---------- Narrow ---------- */

@container amem (max-width: 720px) {
  .ui-amem-row__source { display: none; }
}
@container amem (max-width: 560px) {
  .ui-amem-head { padding-left: max(14px, calc(var(--ui-as-reserve-start, 0px) + 4px)); gap: 8px; }
  .ui-amem-head__new { width: 28px; padding: 0; }
  .ui-amem-head__new-label { position: absolute; width: 1px; height: 1px; overflow: hidden; clip: rect(0 0 0 0); }
  .ui-amem-row { height: auto; min-height: 52px; padding-top: 8px; padding-bottom: 8px; align-items: flex-start; }
  .ui-amem-row > :not(.ui-amem-sheen) { margin-top: 0; }
  .ui-amem-glyph { height: 20px; }
  .ui-amem-row__text { white-space: normal; display: -webkit-box; -webkit-box-orient: vertical; -webkit-line-clamp: 2; }
  .ui-amem-row__review { align-self: center; }
  .ui-amem-composer { flex-wrap: wrap; height: auto; padding: 8px 8px 8px 12px; row-gap: 6px; }
  .ui-amem-composer input { flex-basis: calc(100% - 30px); height: 32px; }
  .ui-amem-composer .ui-amem-picker { margin-left: 16px; }
  .ui-amem-composer .ui-amem-btn--dark { margin-left: auto; }
}
@container amem (max-width: 400px) {
  /* The search folds to its icon and takes the tabs' place while you type */
  .ui-amem-search { flex: 0 0 28px; width: 28px; padding: 0 7px; background: transparent; color: var(--ui-amem-muted); }
  .ui-amem-search input { opacity: 0; }
  .ui-amem-search:hover { background: var(--ui-amem-wash); }
  .ui-amem-search:focus-within, .ui-amem-search[data-filled] { flex: 1 1 auto; width: auto; background: var(--aui-surface, #ffffff); }
  .ui-amem-search:focus-within input, .ui-amem-search[data-filled] input { opacity: 1; }
  .ui-amem-head:has(.ui-amem-search:focus-within) .ui-amem-tabs, .ui-amem[data-searching] .ui-amem-tabs { display: none; }
  .ui-amem-title__n { display: none; }
}
@container amem (max-width: 340px) {
  .ui-amem-tab__long { display: none; }
  .ui-amem-tab__short { display: inline; }
  .ui-amem-title { display: none; }
}

/* Touch screens: bigger targets, no shortcut hints */
@media (pointer: coarse) {
  .ui-amem-tab, .ui-amem-search, .ui-amem-btn, .ui-amem-btn--sm, .ui-amem-picker, .ui-amem-forget, .ui-amem-textbtn { height: 36px; }
  .ui-amem-search { flex-basis: 36px; }
  .ui-amem-head__new { min-width: 36px; }
  .ui-amem-row { min-height: 44px; height: auto; }
  .ui-amem-link { height: 36px; }
  .ui-amem-head { height: 52px; }
}

@media (prefers-reduced-motion: reduce) {
  .ui-amem *, .ui-amem-pane * { transition: none !important; animation: none !important; }
  .ui-amem-sheen { display: none; }
}
`;
