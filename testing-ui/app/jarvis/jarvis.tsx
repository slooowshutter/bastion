"use client";

// Jarvis on the Mac, the demo of docs/TODO.md 107: talk, and the window shows it. Hold right ⌥ (or click the mic) and
// say "put the FitFight workspaces on a board", "open the Strava chat", "what did I ship this week", "make me a morning
// page". A decision model walks the map of the app in steps (107.6.1) or in one call, Haiku 5.5 takes over when it is
// unsure and says the short answer out loud. The panel on the right shows each step, its confidence and its time.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import {
    ArrowLeft,
    Bookmark,
    BookmarkCheck,
    Check,
    CircleAlert,
    FlaskConical,
    Home,
    Inbox,
    Keyboard,
    Lightbulb,
    Loader2,
    MessageSquare,
    Mic,
    MicOff,
    Monitor,
    Plus,
    Settings,
    Square,
    SquareTerminal,
    Trash2,
    Volume2,
    VolumeX,
    Waves,
    X,
    type LucideIcon,
} from "lucide-react";
import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from "react";
import { projects } from "../shared/projects";
import { workspaces as baseWorkspaces } from "../shared/data";
import { Button, ease, Facts, n, Segmented, Status, Tag, tones } from "../notion-layout/notion";
import {
    homeBoard,
    listById,
    listOfScreen,
    pages,
    pageViews,
    rowsOfView,
    screenKey,
    whens,
    workspaceRows,
    type Board,
    type Inside,
    type PageId,
    type Row,
    type Saved,
    type Screen,
    type Seen,
    type ViewSpec,
} from "./model";
import { BoardScreen, bucketsOf, Cell, dateText, layoutIcons, statOf, viewTitle, ViewFrame } from "./views";
import { listen, speak, voices, type Ears, type Speaking } from "./voice";

// ---------- settings of the demo, kept in this browser ----------

const MODELS = [
    { id: "typesafe/jev-1.14", name: "Jev 1.14", note: "TypeSafe. Fastest: 180 ms median on the bench of 30 Nov" },
    { id: "liquid/d1.2-ultra", name: "d1.2-ultra", note: "Liquid. 100% on the bench, 271 ms median" },
    { id: "perplexity/pplx-decider-v1.2", name: "Decider 1.2", note: "Perplexity. 100% with 20 places, weak with many" },
    { id: "anthropic/claude-haiku-5.5", name: "Haiku 5.5 only", note: "The voice agent's brain: no decision model, about 900 ms" },
] as const;
const shortName = (id: string) => MODELS.find((model) => model.id === id)?.name.replace(/ only$/, "") ?? id.split("/").pop() ?? id;

type Prefs = { model: string; mode: "steps" | "flat"; threshold: number; speak: boolean; voice: string };
const defaults: Prefs = { model: "typesafe/jev-1.14", mode: "steps", threshold: 0.7, speak: true, voice: voices[0].id };

function useStored<T>(key: string, initial: T): [T, (next: T | ((old: T) => T)) => void] {
    const [value, setValue] = useState<T>(() => {
        try {
            const raw = window.localStorage.getItem(key);
            return raw ? { ...initial, ...JSON.parse(raw) } : initial;
        } catch (error) {
            console.warn(`Jarvis: ${key} unreadable, using the defaults:`, error);
            return initial;
        }
    });
    const set = useCallback(
        (next: T | ((old: T) => T)) =>
            setValue((old) => {
                const value = typeof next === "function" ? (next as (old: T) => T)(old) : next;
                window.localStorage.setItem(key, JSON.stringify(value));
                return value;
            }),
        [key],
    );
    return [value, set];
}

const seedSaved: Saved[] = [
    { id: "waiting", name: "Waiting on me", screen: { kind: "view", spec: { list: "workspaces", layout: "board", group: "stage", filters: [{ field: "waits", value: "owner" }], title: "Waiting on me" } } },
    { id: "shipped", name: "Shipped this month", screen: { kind: "view", spec: { list: "prs", layout: "calendar", filters: [{ field: "state", value: "merged" }], title: "Shipped this month" } } },
];

// ---------- what a turn is ----------

type Answer = { choice: string; confidence: number; top: [string, number][]; options: number };
type Step = { label: string; by: string; ms: number; cost: number | null; answers: Record<string, Answer>; note?: string };
type Decided = { intent: string; action: "show" | "back" | "keep" | "none" | "highlight"; screen?: Screen; highlight?: string; trace: Step[]; by: "decision" | "haiku"; ms: number; cost: number };
type Turn = {
    id: number;
    text: string;
    from: "voice" | "typed" | "test";
    model: string;
    mode: Prefs["mode"];
    decided?: Decided;
    result?: string;
    line?: string;
    screenMs?: number;
    voiceMs?: number;
    error?: string;
    busy: "deciding" | "speaking" | null;
};

// ---------- what the window shows, as text for the spoken line ----------

const valueText = (list: ReturnType<typeof listOf>, field: string, value: unknown) => {
    const def = list.fields.find((item) => item.id === field);
    if (value === null || value === undefined) return "";
    if (def?.kind === "select") return def.choices.find((choice) => choice.id === value)?.label ?? String(value);
    if (def?.kind === "date") return dateText(String(value));
    if (def?.kind === "number" && def.unit === "$") return `$${Math.round(Number(value))}`;
    return String(value);
};
const listOf = (spec: ViewSpec) => listById[spec.list];

function describeView(spec: ViewSpec, rows: Row[]): string {
    const list = listOf(spec);
    const lines = [`${viewTitle(spec)} (${list.label}, as a ${spec.layout}): ${rows.length} items.`];
    if (spec.filters?.length || spec.when) lines.push(`Only: ${[...(spec.filters ?? []).map((filter) => `${filter.field} = ${valueText(list, filter.field, filter.value)}`), spec.when ? whens.find((when) => when.id === spec.when)?.label : ""].filter(Boolean).join(", ")}.`);
    if (spec.layout === "chart") {
        const { buckets, series, unit, measure } = bucketsOf(list, rows, spec);
        const total = buckets.reduce((sum, bucket) => sum + bucket.parts.reduce((all, part) => all + part.value, 0), 0);
        lines.push(`${measure} in all: ${unit === "$" ? "$" : ""}${Math.round(total)}.`);
        if (series.length > 1) lines.push(`By ${series.map((item) => `${item.label} ${unit === "$" ? "$" : ""}${Math.round(buckets.reduce((sum, bucket) => sum + bucket.parts.filter((part) => part.series === item.id).reduce((all, part) => all + part.value, 0), 0))}`).join(", ")}.`);
        if (list.id === "usage") {
            const week = rowsOfView({ list: "usage", when: "today" });
            lines.push(`Share of the week used now: ${week.map((row) => `${valueText(list, "account", row.values.account)} ${row.values.week}%`).join(", ")}.`);
        }
        return lines.join("\n");
    }
    const group = spec.group ? list.fields.find((field) => field.id === spec.group) : undefined;
    if (group?.kind === "select") lines.push(`By ${group.label.toLowerCase()}: ${group.choices.map((choice) => `${choice.label} ${rows.filter((row) => row.values[group.id] === choice.id).length}`).join(", ")}.`);
    const keys = list.fields.filter((field) => field.id !== list.title).slice(0, 5);
    for (const row of rows.slice(0, 12)) lines.push(`- ${row.values[list.title]} (${keys.map((field) => `${field.label}: ${valueText(list, field.id, row.values[field.id])}`).filter((text) => !text.endsWith(": ")).join(", ")})`);
    if (rows.length > 12) lines.push(`and ${rows.length - 12} more.`);
    return lines.join("\n");
}

function describeBoard(board: Board): string {
    return [
        `A page "${board.title}":`,
        ...board.tiles.map((tile) => {
            if (tile.kind === "stat") {
                const { value, unit } = statOf(tile);
                return `- ${tile.label}: ${unit === "$" ? "$" : ""}${Math.round(value)}${unit === "%" ? "%" : ""}`;
            }
            if (tile.kind === "view") return describeView(tile.spec, rowsOfView(tile.spec)).split("\n").slice(0, 6).join("\n");
            return `- ${tile.text}`;
        }),
    ].join("\n");
}

function describe(screen: Screen): string {
    switch (screen.kind) {
        case "page":
            if (screen.page === "home") return describeBoard(homeBoard);
            if (screen.page === "settings") return "The Settings page: the voice, the decision model, the steps or one call, the bar of confidence.";
            return describeView(pageViews[screen.page] as ViewSpec, rowsOfView(pageViews[screen.page] as ViewSpec));
        case "view":
            return describeView(screen.spec, rowsOfView(screen.spec));
        case "board":
            return describeBoard(screen.board);
        case "workspace": {
            const row = workspaceRows().find((item) => item.id === screen.id);
            const project = projects[screen.id];
            if (!row || !project) return "A workspace that does not exist.";
            const list = listById.workspaces;
            const v = row.values;
            const checks = project.checks.map((check) => `${check.name} ${check.state}`).join(", ");
            return [
                `The workspace "${v.title}" (${valueText(list, "project", v.project)}), ${valueText(list, "stage", v.stage)}, agent ${valueText(list, "agent", v.agent)}, waits on ${valueText(list, "waits", v.waits)}, branch ${v.branch}${v.pr ? `, PR ${v.pr}` : ""}, ${v.lines} lines changed, last activity ${dateText(String(v.updated))}.`,
                `Open now: ${screen.inside ?? "overview"}.`,
                `Chats: ${project.chats.map((chat) => `"${chat.title}" (${chat.state})`).join(", ")}.`,
                checks ? `Checks: ${checks}.` : "No checks.",
                screen.inside?.startsWith("chat:") ? `Last message: ${lastText(screen.id, screen.inside.slice(5))}` : "",
            ]
                .filter(Boolean)
                .join("\n");
        }
    }
}

function lastText(workspace: string, chatId: string): string {
    const chat = projects[workspace]?.chats.find((item) => item.id === chatId);
    const message = chat?.messages.at(-1);
    const text = message?.blocks.map((block) => (block.type === "text" ? block.text : "")).join(" ") ?? "";
    return text.replace(/\[\[[^\]]+\]\]/g, "").slice(0, 300);
}

function seenOf(screen: Screen): Seen[] {
    if (screen.kind === "workspace") return (projects[screen.id]?.chats ?? []).map((chat) => ({ kind: "row", id: `${screen.id}/${chat.id}`, label: `the chat "${chat.title}"`, opens: { workspace: screen.id, inside: `chat:${chat.id}` } }));
    const spec = screen.kind === "board" ? (screen.board.tiles.find((tile) => tile.kind === "view") as { spec: ViewSpec } | undefined)?.spec : screen.kind === "page" && screen.page === "home" ? (homeBoard.tiles.find((tile) => tile.kind === "view") as { spec: ViewSpec }).spec : listOfScreen(screen);
    if (!spec) return [];
    const list = listOf(spec);
    return rowsOfView(spec)
        .slice(0, 12)
        .map((row) => ({ kind: "row" as const, id: row.id, label: String(row.values[list.title]), opens: row.opens }));
}

const nameOf = (screen: Screen): string => {
    switch (screen.kind) {
        case "page":
            return pages.find((page) => page.id === screen.page)?.label ?? screen.page;
        case "workspace":
            return String(workspaceRows().find((row) => row.id === screen.id)?.values.title ?? screen.id);
        case "view":
            return viewTitle(screen.spec);
        case "board":
            return screen.board.title;
    }
};

// ---------- the test of 107.11 ----------

type Expect = { page?: PageId; workspace?: string; inside?: string; list?: string; layout?: string; filter?: [string, string]; when?: string; board?: true; chat?: true };
const TEST: { text: string; expect: Expect }[] = [
    { text: "show me the usage", expect: { list: "usage" } },
    { text: "uh okay so can you like pull up the um the usage thing", expect: { list: "usage" } },
    { text: "what's waiting on me", expect: { list: "needs" } },
    { text: "show me the tie-break workspace", expect: { workspace: "tie-break" } },
    { text: "open the voice agent workspace", expect: { workspace: "voice-agent" } },
    { text: "open the settings copy chat in the strava workspace", expect: { workspace: "strava", inside: "chat:strava-copy" } },
    { text: "what are the checks of the admin charts PR", expect: { workspace: "admin-charts", inside: "checks" } },
    { text: "show all my workspaces as a board", expect: { list: "workspaces", layout: "board" } },
    { text: "put the fitfight workspaces on a board by stage", expect: { list: "workspaces", layout: "board", filter: ["project", "fitfight"] } },
    { text: "what did I ship this week", expect: { list: "prs", when: "week" } },
    { text: "show me the PRs as a table", expect: { list: "prs", layout: "table" } },
    { text: "show my talks on a calendar", expect: { list: "talks", layout: "calendar" } },
    { text: "which account is almost out of its week", expect: { list: "usage" } },
    { text: "montre-moi les machines", expect: { list: "machines" } },
    { text: "make me a morning page with what's waiting, what shipped and my usage", expect: { board: true } },
    { text: "thanks, that's all for now", expect: { chat: true } },
];

function judge(expect: Expect, decided: Decided | undefined): boolean {
    if (!decided) return false;
    if (expect.chat) return decided.action === "none";
    const screen = decided.screen;
    if (!screen || decided.action !== "show") return false;
    if (expect.board) return screen.kind === "board";
    if (expect.page) return screen.kind === "page" && screen.page === expect.page;
    if (expect.workspace) return screen.kind === "workspace" && screen.id === expect.workspace && (!expect.inside || screen.inside === expect.inside);
    const spec = listOfScreen(screen);
    if (!spec || spec.list !== expect.list) return false;
    if (expect.layout && spec.layout !== expect.layout) return false;
    if (expect.filter && !(spec.filters ?? []).some((filter) => filter.field === expect.filter?.[0] && filter.value === expect.filter[1])) return false;
    if (expect.when && spec.when !== expect.when) return false;
    return true;
}

// ---------- the page ----------

export function Jarvis() {
    const reduce = useReducedMotion();
    const [prefs, setPrefs] = useStored<Prefs>("jarvis.prefs", defaults);
    const [savedStore, setSavedStore] = useStored<{ views: Saved[] }>("jarvis.saved", { views: seedSaved });
    const saved = savedStore.views;
    const [screen, setScreen] = useState<Screen>({ kind: "page", page: "home" });
    const [history, setHistory] = useState<Screen[]>([]);
    const [highlight, setHighlight] = useState<string | undefined>();
    const [flash, setFlash] = useState(0);
    const [turns, setTurns] = useState<Turn[]>([]);
    const [listening, setListening] = useState<"off" | "starting" | "on">("off");
    const [holding, setHolding] = useState(false);
    const [interim, setInterim] = useState("");
    const [earsBy, setEarsBy] = useState<string>("");
    const [earsError, setEarsError] = useState("");
    const [typed, setTyped] = useState("");
    const [testOpen, setTestOpen] = useState(false);
    const ears = useRef<Ears | null>(null);
    const speaking = useRef<Speaking | null>(null);
    const screenRef = useRef(screen);
    screenRef.current = screen;
    const nextId = useRef(1);

    const go = useCallback((next: Screen, byVoice = false) => {
        setHistory((old) => [...old.slice(-30), screenRef.current]);
        setScreen(next);
        setHighlight(undefined);
        if (byVoice) setFlash((count) => count + 1);
    }, []);
    const back = useCallback((byVoice = false) => {
        setHistory((old) => {
            const previous = old.at(-1);
            if (previous) {
                setScreen(previous);
                if (byVoice) setFlash((count) => count + 1);
            }
            return old.slice(0, -1);
        });
    }, []);
    const keep = useCallback(
        (target: Screen): string | null => {
            if (target.kind !== "view" && target.kind !== "board") return null;
            const name = target.kind === "view" ? viewTitle(target.spec) : target.board.title;
            const id = `v${Date.now().toString(36)}`;
            setSavedStore((old) => ({ views: [...old.views, { id, name, screen: target.kind === "view" ? { kind: "view", spec: { ...target.spec, title: name } } : target }] }));
            return name;
        },
        [setSavedStore],
    );
    const isSaved = saved.some((view) => screenKey(view.screen) === screenKey(screen) || (screen.kind === "view" && view.screen.kind === "view" && JSON.stringify({ ...view.screen.spec, title: undefined }) === JSON.stringify({ ...screen.spec, title: undefined })));

    const patch = (id: number, change: Partial<Turn>) => setTurns((old) => old.map((turn) => (turn.id === id ? { ...turn, ...change } : turn)));

    /** One sentence, from the ears, the keyboard or the test: decide, show, then say it. */
    const handle = useCallback(
        async (text: string, from: Turn["from"], options: { quiet?: boolean; mode?: Prefs["mode"]; screen?: Screen } = {}): Promise<Decided | undefined> => {
            const id = nextId.current++;
            const mode = options.mode ?? prefs.mode;
            const at = performance.now();
            const current = options.screen ?? screenRef.current;
            setTurns((old) => [...old.slice(-60), { id, text, from, model: prefs.model, mode, busy: "deciding" }]);
            speaking.current?.stop();
            let decided: Decided;
            try {
                const response = await fetch("/api/jarvis/decide", {
                    method: "POST",
                    headers: { "Content-Type": "application/json" },
                    body: JSON.stringify({ text, mode, model: prefs.model, threshold: prefs.threshold, screen: current, saved, seen: seenOf(current) }),
                });
                const body = (await response.json()) as Decided & { error?: string };
                if (!response.ok || body.error) throw new Error(body.error ?? `decide: ${response.status}`);
                decided = body;
            } catch (error) {
                patch(id, { busy: null, error: error instanceof Error ? error.message : String(error) });
                return undefined;
            }
            let result = "Nothing changed";
            let after = current;
            if (from !== "test") {
                if (decided.action === "show" && decided.screen) {
                    go(decided.screen, true);
                    after = decided.screen;
                    result = nameOf(decided.screen);
                } else if (decided.action === "back") {
                    after = history.at(-1) ?? current;
                    back(true);
                    result = `Back to ${nameOf(after)}`;
                } else if (decided.action === "keep") {
                    const name = keep(current);
                    result = name ? `Saved “${name}”` : "Nothing to save here";
                } else if (decided.action === "highlight" && decided.highlight) {
                    setHighlight(decided.highlight);
                    requestAnimationFrame(() => document.querySelector(`[data-row="${CSS.escape(decided.highlight ?? "")}"]`)?.scrollIntoView({ block: "center", behavior: reduce ? "auto" : "smooth" }));
                    result = "Lit the item";
                }
            } else if (decided.action === "show" && decided.screen) result = nameOf(decided.screen);
            const screenMs = Math.round(performance.now() - at);
            patch(id, { decided, result, screenMs, busy: options.quiet ? null : "speaking" });
            if (options.quiet) return decided;
            try {
                const shown =
                    decided.action === "keep"
                        ? `Done: ${result}, now in the sidebar under Views.`
                        : decided.action === "none"
                          ? `Nothing changed. Still on: ${describe(current).split("\n")[0]}`
                          : `The window changed as he asked. It shows now:\n${describe(after)}`;
                // A request that changed the window (group it, only these, keep it) was done: say it as a show. Only a
                // request that changed nothing waits for Chief.
                const intent = decided.action === "none" ? decided.intent : decided.intent === "question" ? "question" : "show";
                const response = await fetch("/api/jarvis/say", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ text, intent, shown }) });
                const body = (await response.json()) as { line?: string; error?: string };
                if (!response.ok || !body.line) throw new Error(body.error ?? `say: ${response.status}`);
                patch(id, { line: body.line });
                if (prefs.speak) {
                    const voice = speak(body.line, prefs.voice);
                    speaking.current = voice;
                    talking.current = true;
                    voice.started.then((time) => patch(id, { voiceMs: Math.round(time - at) }));
                    await voice.done;
                    // The room still rings for a moment after the last word.
                    setTimeout(() => (talking.current = speaking.current !== voice ? talking.current : false), 400);
                }
                patch(id, { busy: null });
            } catch (error) {
                patch(id, { busy: null, error: error instanceof Error ? error.message : String(error) });
            }
            return decided;
        },
        [prefs, saved, go, back, keep, history, reduce],
    );
    const handleRef = useRef(handle);
    handleRef.current = handle;

    // ---------- the ears ----------

    const conversation = useRef(false);
    const holdingRef = useRef(false);
    // While the agent speaks, an open mic hears it: its words are not the owner's. Holding ⌥ still cuts in.
    const talking = useRef(false);
    const hears = () => holdingRef.current || (conversation.current && !talking.current);
    const startEars = useCallback(async () => {
        if (ears.current) return;
        setListening("starting");
        setEarsError("");
        ears.current = await listen({
            interim: (text) => {
                if (hears()) setInterim(text);
            },
            final: (text) => {
                if (!hears()) return;
                setInterim("");
                void handleRef.current(text, "voice");
            },
            error: (why) => setEarsError(why),
            ready: (by) => {
                setEarsBy(by);
                setListening("on");
            },
        });
    }, []);
    const stopEars = useCallback(async () => {
        const current = ears.current;
        ears.current = null;
        setListening("off");
        setInterim("");
        await current?.stop();
    }, []);
    const toggleConversation = () => {
        conversation.current = !conversation.current;
        if (conversation.current) void startEars();
        else void stopEars();
        setListening(conversation.current ? "starting" : "off");
    };

    // Hold right ⌥ to talk: the ears open on the press and close a moment after the release, so the last words arrive.
    useEffect(() => {
        const down = (event: KeyboardEvent) => {
            if (event.code !== "AltRight" || event.repeat || holdingRef.current) return;
            holdingRef.current = true;
            setHolding(true);
            speaking.current?.stop();
            talking.current = false;
            void startEars();
        };
        const up = (event: KeyboardEvent) => {
            if (event.code !== "AltRight") return;
            setHolding(false);
            setTimeout(() => {
                holdingRef.current = false;
                if (!conversation.current) void stopEars();
            }, 1200);
        };
        window.addEventListener("keydown", down);
        window.addEventListener("keyup", up);
        return () => {
            window.removeEventListener("keydown", down);
            window.removeEventListener("keyup", up);
        };
    }, [startEars, stopEars]);
    useEffect(() => () => void ears.current?.stop(), []);

    // ---------- the test ----------

    const [runs, setRuns] = useState<Record<string, { mode: Prefs["mode"]; model: string; decided?: Decided; ms: number; right: boolean }[]>>({});
    const [testing, setTesting] = useState(false);
    const runTest = async (modes: Prefs["mode"][]) => {
        setTesting(true);
        setRuns({});
        for (const mode of modes)
            for (const item of TEST) {
                const at = performance.now();
                const decided = await handle(item.text, "test", { quiet: true, mode, screen: { kind: "page", page: "home" } });
                const ms = Math.round(performance.now() - at);
                setRuns((old) => ({ ...old, [item.text]: [...(old[item.text] ?? []), { mode, model: prefs.model, decided, ms, right: judge(item.expect, decided) }] }));
            }
        setTesting(false);
    };

    // ---------- layout ----------

    const needsCount = rowsOfView({ list: "needs" }).length;
    const status = holding || (listening === "on" && conversation.current) ? (interim ? "hearing" : "listening") : listening === "starting" ? "starting" : turns.at(-1)?.busy ?? "idle";

    return (
        <div className="flex h-screen w-screen overflow-hidden font-sans" style={{ background: "var(--theme-sheet)", color: n.text }}>
            <Sidebar screen={screen} saved={saved} needs={needsCount} go={(next) => go(next)} remove={(id) => setSavedStore((old) => ({ views: old.views.filter((view) => view.id !== id) }))} />
            <main className="relative flex min-w-0 flex-1 flex-col" style={{ background: "var(--theme-window)" }}>
                <motion.div key={flash} className="pointer-events-none absolute inset-0 z-20" initial={{ boxShadow: flash ? "inset 0 0 0 2px var(--theme-accent), inset 0 0 60px -20px var(--theme-accent)" : "none" }} animate={{ boxShadow: "inset 0 0 0 0px transparent" }} transition={{ duration: 1.1, ease }} />
                <TopBar screen={screen} canBack={history.length > 0} back={() => back()} saved={isSaved} keep={() => keep(screen)} />
                <div className="@container relative min-h-0 flex-1 overflow-y-auto [scrollbar-width:thin]">
                    <AnimatePresence mode="wait" initial={false}>
                        <motion.div key={screenKey(screen)} initial={{ opacity: 0, y: reduce ? 0 : 8 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0, y: reduce ? 0 : -4 }} transition={{ duration: 0.16, ease }} className="px-[clamp(20px,3cqw,48px)] pb-40 pt-6">
                            <ScreenBody screen={screen} highlight={highlight} go={(next) => go(next)} prefs={prefs} setPrefs={setPrefs} resetSaved={() => setSavedStore({ views: seedSaved })} />
                        </motion.div>
                    </AnimatePresence>
                </div>
                <VoiceBar
                    status={status}
                    interim={interim}
                    listening={conversation.current && listening !== "off"}
                    earsBy={earsBy}
                    earsError={earsError}
                    toggle={toggleConversation}
                    typed={typed}
                    setTyped={setTyped}
                    submit={() => {
                        const text = typed.trim();
                        if (!text) return;
                        setTyped("");
                        void handle(text, "typed");
                    }}
                    stopVoice={() => speaking.current?.stop()}
                />
            </main>
            <Panel turns={turns} prefs={prefs} setPrefs={setPrefs} openTest={() => setTestOpen(true)} clear={() => setTurns([])} try={(text) => void handle(text, "typed")} />
            <AnimatePresence>{testOpen ? <TestSheet runs={runs} testing={testing} run={runTest} close={() => setTestOpen(false)} prefs={prefs} /> : null}</AnimatePresence>
        </div>
    );
}

// ---------- the sidebar ----------

const pageIcons: Record<PageId, LucideIcon> = { home: Home, needs: Inbox, ideas: Lightbulb, usage: Waves, talks: Mic, machines: Monitor, settings: Settings };

function SideItem({ icon: Icon, label, active, onClick, right, dot }: { icon?: LucideIcon; label: ReactNode; active?: boolean; onClick: () => void; right?: ReactNode; dot?: string }) {
    return (
        <button type="button" onClick={onClick} className="group flex h-[30px] w-full items-center gap-2 rounded-[6px] px-2 text-left text-[14px] hover:bg-[var(--theme-tint)]" style={{ background: active ? n.press : undefined, color: active ? n.text : n.soft }}>
            {Icon ? <Icon size={16} strokeWidth={1.75} className="shrink-0" /> : null}
            {dot ? <span className="ml-1 mr-0.5 size-[7px] shrink-0 rounded-full" style={{ background: dot }} /> : null}
            <span className="min-w-0 flex-1 truncate">{label}</span>
            {right}
        </button>
    );
}

function Sidebar({ screen, saved, needs, go, remove }: { screen: Screen; saved: Saved[]; needs: number; go: (screen: Screen) => void; remove: (id: string) => void }) {
    const key = screenKey(screen);
    const groups = useMemo(() => {
        const rows = workspaceRows();
        return listById.workspaces.fields.find((field) => field.id === "project")?.kind === "select"
            ? (listById.workspaces.fields.find((field) => field.id === "project") as { choices: { id: string; label: string; tone: keyof typeof tones }[] }).choices.map((choice) => ({ ...choice, rows: rows.filter((row) => row.values.project === choice.id) })).filter((group) => group.rows.length)
            : [];
    }, []);
    return (
        <aside className="flex w-[252px] shrink-0 flex-col border-r" style={{ borderColor: n.line, background: "var(--theme-sheet)" }}>
            <div className="flex h-12 items-center gap-2 px-3">
                {/* eslint-disable-next-line @next/next/no-img-element */}
                <img src="/icon.svg" alt="" className="size-6 rounded-[6px]" />
                <span className="text-[15px] font-semibold">Bastion</span>
                <span className="ml-auto rounded-full px-2 py-0.5 text-[11.5px] font-medium" style={{ background: "color-mix(in srgb, var(--theme-accent) 22%, transparent)", color: n.text }}>
                    Jarvis
                </span>
            </div>
            <nav className="min-h-0 flex-1 overflow-y-auto px-2 pb-4 [scrollbar-width:thin]">
                {pages.map((page) => (
                    <SideItem
                        key={page.id}
                        icon={pageIcons[page.id]}
                        label={page.label}
                        active={key === `page:${page.id}`}
                        onClick={() => go({ kind: "page", page: page.id })}
                        right={
                            page.id === "needs" ? (
                                <span className="rounded-full px-1.5 text-[12px] tabular-nums" style={{ background: tones.orange.fill, color: "#fff" }}>
                                    {needs}
                                </span>
                            ) : null
                        }
                    />
                ))}
                <div className="mb-1 mt-5 flex items-center px-2 text-[12.5px] font-medium" style={{ color: n.faint }}>
                    Views
                    <button type="button" aria-label="New view" title="New view: a table of workspaces to change by hand or by voice" onClick={() => go({ kind: "view", spec: { list: "workspaces", layout: "table" } })} className="ml-auto flex size-5 items-center justify-center rounded-[4px] hover:bg-[var(--theme-tint)]">
                        <Plus size={14} />
                    </button>
                </div>
                {saved.map((view) => {
                    const Icon = view.screen.kind === "view" ? layoutIcons[view.screen.spec.layout] : layoutIcons.dashboard;
                    return (
                        <SideItem
                            key={view.id}
                            icon={Icon}
                            label={view.name}
                            active={key === screenKey(view.screen)}
                            onClick={() => go(view.screen)}
                            right={
                                <span
                                    role="button"
                                    tabIndex={0}
                                    aria-label={`Remove ${view.name}`}
                                    onClick={(event) => {
                                        event.stopPropagation();
                                        remove(view.id);
                                    }}
                                    onKeyDown={(event) => event.key === "Enter" && remove(view.id)}
                                    className="hidden size-5 items-center justify-center rounded-[4px] hover:bg-[var(--theme-press)] group-hover:flex"
                                >
                                    <X size={12} />
                                </span>
                            }
                        />
                    );
                })}
                {groups.map((group) => (
                    <div key={group.id}>
                        <div className="mb-1 mt-5 px-2 text-[12.5px] font-medium" style={{ color: n.faint }}>
                            {group.label}
                        </div>
                        {group.rows.map((row) => {
                            const agent = listById.workspaces.fields.find((field) => field.id === "agent");
                            const tone = agent?.kind === "select" ? agent.choices.find((choice) => choice.id === row.values.agent)?.tone ?? "gray" : "gray";
                            return <SideItem key={row.id} dot={tones[tone].dot} label={String(row.values.title)} active={screen.kind === "workspace" && screen.id === row.id} onClick={() => go({ kind: "workspace", id: row.id })} />;
                        })}
                    </div>
                ))}
            </nav>
        </aside>
    );
}

// ---------- the top bar and the screens ----------

function TopBar({ screen, canBack, back, saved, keep }: { screen: Screen; canBack: boolean; back: () => void; saved: boolean; keep: () => void }) {
    const savable = screen.kind === "view" || screen.kind === "board";
    return (
        <div className="flex h-12 shrink-0 items-center gap-2 border-b px-4" style={{ borderColor: n.line }}>
            <button type="button" aria-label="Back" disabled={!canBack} onClick={back} className="flex size-7 items-center justify-center rounded-[6px] hover:bg-[var(--theme-tint)] disabled:opacity-30" style={{ color: n.soft }}>
                <ArrowLeft size={16} />
            </button>
            <span className="truncate text-[14px]" style={{ color: n.soft }}>
                {screen.kind === "workspace" ? "Workspace" : screen.kind === "board" ? "Made for you" : screen.kind === "view" ? "View" : "Page"}
                <span className="mx-1.5" style={{ color: n.faint }}>
                    /
                </span>
                <span style={{ color: n.text }}>{nameOf(screen)}</span>
            </span>
            {savable ? (
                <span className="ml-auto">
                    {saved ? (
                        <span className="flex items-center gap-1.5 text-[13px]" style={{ color: n.soft }}>
                            <BookmarkCheck size={15} /> In your views
                        </span>
                    ) : (
                        <Button small icon={Bookmark} onClick={keep}>
                            Keep this view
                        </Button>
                    )}
                </span>
            ) : null}
        </div>
    );
}

function Title({ children, sub }: { children: ReactNode; sub?: ReactNode }) {
    return (
        <div className="mb-5">
            <h1 className="text-[30px] font-bold leading-tight tracking-[-0.02em]" style={{ color: n.text }}>
                {children}
            </h1>
            {sub ? (
                <div className="mt-1.5 text-[14px]" style={{ color: n.soft }}>
                    {sub}
                </div>
            ) : null}
        </div>
    );
}

function ScreenBody({ screen, highlight, go, prefs, setPrefs, resetSaved }: { screen: Screen; highlight?: string; go: (screen: Screen) => void; prefs: Prefs; setPrefs: (next: Prefs) => void; resetSaved: () => void }) {
    const open = (row: Row) => row.opens && go({ kind: "workspace", id: row.opens.workspace, inside: row.opens.inside as Inside | undefined });
    const openView = (spec: ViewSpec) => go({ kind: "view", spec });
    switch (screen.kind) {
        case "page":
            if (screen.page === "home")
                return (
                    <>
                        <Title sub={new Date().toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" })}>Good {new Date().getHours() < 12 ? "morning" : new Date().getHours() < 18 ? "afternoon" : "evening"}</Title>
                        <BoardScreen board={homeBoard} onOpen={open} onOpenView={openView} />
                    </>
                );
            if (screen.page === "settings") return <SettingsPage prefs={prefs} setPrefs={setPrefs} resetSaved={resetSaved} />;
            return (
                <>
                    <Title sub={pages.find((page) => page.id === screen.page)?.about}>{pages.find((page) => page.id === screen.page)?.label}</Title>
                    <ViewFrame spec={pageViews[screen.page] as ViewSpec} onOpen={open} highlight={highlight} onChange={openView} />
                </>
            );
        case "view":
            return (
                <>
                    <Title sub={listById[screen.spec.list].about}>{viewTitle(screen.spec)}</Title>
                    <ViewFrame spec={screen.spec} onOpen={open} highlight={highlight} onChange={openView} />
                </>
            );
        case "board":
            return (
                <>
                    <Title sub={screen.by ? `Made for your question by ${screen.by}, from the app's own parts. Every number is counted by the app.` : undefined}>{screen.board.title}</Title>
                    <BoardScreen board={screen.board} onOpen={open} onOpenView={openView} />
                </>
            );
        case "workspace":
            return <WorkspacePage id={screen.id} inside={screen.inside ?? "overview"} go={go} />;
    }
}

// ---------- a workspace ----------

/** A chat's text as the app shows it: **bold**, `code`, and [[path:line]] links as their path. */
function rich(text: string): ReactNode[] {
    return text
        .replace(/\[\[([^\]:]+)(?::[^\]]+)?\]\]/g, "`$1`")
        .split(/(\*\*[^*]+\*\*|`[^`]+`)/g)
        .map((part, index) =>
            part.startsWith("**") ? (
                <strong key={index} className="font-semibold">
                    {part.slice(2, -2)}
                </strong>
            ) : part.startsWith("`") ? (
                <code key={index} className="rounded-[4px] px-1 py-px font-mono text-[12.5px]" style={{ background: n.tint, color: "#EB8F8F" }}>
                    {part.slice(1, -1)}
                </code>
            ) : (
                part
            ),
        );
}

function WorkspacePage({ id, inside, go }: { id: string; inside: Inside; go: (screen: Screen) => void }) {
    const row = workspaceRows().find((item) => item.id === id);
    const project = projects[id];
    const space = baseWorkspaces.find((item) => item.id === id);
    if (!row || !project || !space) return <Title>That workspace is gone</Title>;
    const list = listById.workspaces;
    const field = (name: string) => list.fields.find((item) => item.id === name) as (typeof list.fields)[number];
    const tabs: { key: Inside; label: string; icon: LucideIcon }[] = [
        { key: "overview", label: "Overview", icon: Home },
        ...project.chats.map((chat) => ({ key: `chat:${chat.id}` as Inside, label: chat.title, icon: MessageSquare })),
        ...project.terminals.map((terminal) => ({ key: `terminal:${terminal.id}` as Inside, label: terminal.title, icon: SquareTerminal })),
        { key: "changes", label: `Changes ${project.changes.length}`, icon: Square },
        { key: "checks", label: "Checks", icon: Check },
    ];
    const chat = inside.startsWith("chat:") ? project.chats.find((item) => item.id === inside.slice(5)) : undefined;
    const terminal = inside.startsWith("terminal:") ? project.terminals.find((item) => item.id === inside.slice(9)) : undefined;
    return (
        <>
            <div className="mb-2 flex flex-wrap items-center gap-2">
                <Cell field={field("project")} value={row.values.project} />
                <Cell field={field("stage")} value={row.values.stage} />
                <Cell field={field("agent")} value={row.values.agent} />
            </div>
            <Title
                sub={
                    <span className="font-mono text-[13px]">
                        {space.branch}
                        {space.pr ? ` · PR #${space.pr}` : ""} · +{space.added} −{space.removed}
                    </span>
                }
            >
                {space.title}
            </Title>
            <div className="mb-5 flex gap-1 overflow-x-auto border-b [scrollbar-width:none]" style={{ borderColor: n.line }}>
                {tabs.map((tab) => {
                    const active = tab.key === inside;
                    return (
                        <button key={tab.key} type="button" onClick={() => go({ kind: "workspace", id, inside: tab.key })} className="relative flex h-9 shrink-0 items-center gap-1.5 rounded-[6px] px-2.5 text-[13.5px] hover:bg-[var(--theme-tint)]" style={{ color: active ? n.text : n.soft }}>
                            <tab.icon size={14} strokeWidth={1.75} />
                            {tab.label}
                            {active ? <motion.span layoutId="ws-tab" className="absolute inset-x-1.5 -bottom-px h-[2px] rounded-full" style={{ background: n.text }} /> : null}
                        </button>
                    );
                })}
            </div>
            {inside === "overview" ? (
                <div className="grid gap-8 @[900px]:grid-cols-[minmax(0,1fr)_320px]">
                    <div>
                        <h2 className="mb-2 text-[16px] font-semibold">Chats</h2>
                        {project.chats.map((item) => (
                            <button key={item.id} type="button" onClick={() => go({ kind: "workspace", id, inside: `chat:${item.id}` })} className="flex h-11 w-full items-center gap-3 rounded-[6px] px-2 text-left hover:bg-[var(--theme-tint)]">
                                <MessageSquare size={15} style={{ color: n.soft }} />
                                <span className="flex-1 truncate text-[14.5px]">{item.title}</span>
                                <Cell field={field("agent")} value={item.state} />
                                <span className="text-[12.5px]" style={{ color: n.faint }}>
                                    {item.model}
                                </span>
                            </button>
                        ))}
                        <h2 className="mb-2 mt-7 text-[16px] font-semibold">Changes</h2>
                        {project.changes.slice(0, 8).map((change) => (
                            <div key={change.path} className="flex h-8 items-center gap-3 px-2 font-mono text-[12.5px]">
                                <span className="min-w-0 flex-1 truncate" style={{ color: n.soft }}>
                                    {change.path}
                                </span>
                                <span style={{ color: tones.green.dot }}>+{change.added}</span>
                                <span style={{ color: tones.red.dot }}>−{change.removed}</span>
                            </div>
                        ))}
                    </div>
                    <div className="flex flex-col gap-4">
                        <Facts
                            rows={[
                                ["Waits on", <Cell key="w" field={field("waits")} value={row.values.waits} />],
                                ["Machine", <Cell key="m" field={field("machine")} value={row.values.machine} />],
                                ["Created", dateText(String(row.values.created), true)],
                                ["Last activity", dateText(String(row.values.updated), true)],
                            ]}
                        />
                        <ChecksList checks={project.checks} />
                    </div>
                </div>
            ) : null}
            {chat ? (
                <div className="flex max-w-[860px] flex-col gap-5">
                    {chat.messages.map((message) => (
                        <div key={message.id} className={message.role === "user" ? "self-end rounded-[12px] px-4 py-2.5" : ""} style={message.role === "user" ? { background: n.tint, maxWidth: "80%" } : undefined}>
                            {message.role === "agent" ? (
                                <div className="mb-1.5 text-[12.5px]" style={{ color: n.faint }}>
                                    {chat.model} · {message.time}
                                </div>
                            ) : null}
                            {message.blocks.map((block, index) =>
                                block.type === "text" ? (
                                    <p key={index} className="whitespace-pre-wrap text-[14.5px] leading-[1.6]" style={{ color: n.text }}>
                                        {rich(block.text)}
                                    </p>
                                ) : block.type === "tools" ? (
                                    <div key={index} className="my-2 text-[13px]" style={{ color: n.soft }}>
                                        {block.summary}
                                    </div>
                                ) : block.type === "approval" ? (
                                    <div key={index} className="my-2 rounded-[8px] p-3 text-[13.5px]" style={{ background: tones.orange.wash }}>
                                        <div className="font-medium">{block.title}</div>
                                        <code className="mt-1 block font-mono text-[12.5px]" style={{ color: n.soft }}>
                                            {block.command}
                                        </code>
                                    </div>
                                ) : null,
                            )}
                        </div>
                    ))}
                </div>
            ) : null}
            {terminal ? (
                <pre className="overflow-x-auto rounded-[10px] p-4 font-mono text-[12.5px] leading-[1.6]" style={{ background: "#141414", boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                    {terminal.lines.map((line, index) => (
                        <div key={index} style={{ color: line.kind === "err" ? tones.red.dot : line.kind === "ok" ? tones.green.dot : line.kind === "dim" ? n.faint : line.kind === "prompt" ? n.text : n.soft }}>
                            {line.kind === "prompt" ? "$ " : ""}
                            {line.text}
                        </div>
                    ))}
                </pre>
            ) : null}
            {inside === "changes"
                ? project.changes.map((change) => (
                      <div key={change.path} className="flex h-9 items-center gap-3 border-b px-2 font-mono text-[13px]" style={{ borderColor: n.line }}>
                          <span className="min-w-0 flex-1 truncate">{change.path}</span>
                          <span style={{ color: tones.green.dot }}>+{change.added}</span>
                          <span style={{ color: tones.red.dot }}>−{change.removed}</span>
                      </div>
                  ))
                : null}
            {inside === "checks" ? <ChecksList checks={project.checks} big /> : null}
        </>
    );
}

function ChecksList({ checks, big = false }: { checks: { name: string; state: string; duration: string }[]; big?: boolean }) {
    const tone = (state: string) => (state === "passed" ? "green" : state === "failed" ? "red" : state === "running" ? "blue" : "gray");
    return (
        <div className={big ? "max-w-[640px]" : "rounded-[10px] p-3"} style={big ? undefined : { boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            {big ? null : <div className="mb-2 text-[13px] font-medium">Checks</div>}
            {checks.length ? (
                checks.map((check) => (
                    <div key={check.name} className="flex h-9 items-center gap-2 text-[14px]">
                        <span className="min-w-0 flex-1 truncate">{check.name}</span>
                        <span className="text-[12.5px] tabular-nums" style={{ color: n.faint }}>
                            {check.duration}
                        </span>
                        <Status tone={tone(check.state)} busy={check.state === "running"}>
                            {check.state[0].toUpperCase() + check.state.slice(1)}
                        </Status>
                    </div>
                ))
            ) : (
                <div className="text-[13px]" style={{ color: n.faint }}>
                    No checks yet.
                </div>
            )}
        </div>
    );
}

// ---------- settings ----------

function SettingsPage({ prefs, setPrefs, resetSaved }: { prefs: Prefs; setPrefs: (next: Prefs) => void; resetSaved: () => void }) {
    const Row = ({ label, about, children }: { label: string; about: string; children: ReactNode }) => (
        <div className="flex items-center gap-6 border-b py-4" style={{ borderColor: n.line }}>
            <div className="min-w-0 flex-1">
                <div className="text-[14.5px]">{label}</div>
                <div className="mt-0.5 text-[13px]" style={{ color: n.soft }}>
                    {about}
                </div>
            </div>
            {children}
        </div>
    );
    const select = (value: string, options: { id: string; label: string }[], onChange: (id: string) => void, label: string) => (
        <select aria-label={label} value={value} onChange={(event) => onChange(event.target.value)} className="h-8 rounded-[6px] px-2 text-[13.5px]" style={{ background: n.tint, color: n.text }}>
            {options.map((option) => (
                <option key={option.id} value={option.id}>
                    {option.label}
                </option>
            ))}
        </select>
    );
    return (
        <div className="max-w-[760px]">
            <Title sub="Kept in this browser for the demo. In the app, every setting lives on the 14.">Settings</Title>
            <h2 className="mt-2 text-[16px] font-semibold">Voice</h2>
            <Row label="Say the answer out loud" about="One or two short sentences by Haiku 5.5, in the voice below. The detail stays on screen.">
                <Segmented
                    label="Speak"
                    value={prefs.speak ? "on" : "off"}
                    onChange={(id) => setPrefs({ ...prefs, speak: id === "on" })}
                    options={[
                        { id: "on", label: "On" },
                        { id: "off", label: "Off" },
                    ]}
                />
            </Row>
            <Row label="Voice" about="Azure Speech, as Bastion's own voice agent (part 23). Each one speaks English and French.">
                {select(prefs.voice, voices, (voice) => setPrefs({ ...prefs, voice }), "Voice")}
            </Row>
            <h2 className="mt-8 text-[16px] font-semibold">Choosing the screen</h2>
            <Row label="Decision model" about={MODELS.find((model) => model.id === prefs.model)?.note ?? ""}>
                {select(
                    prefs.model,
                    MODELS.map((model) => ({ id: model.id, label: model.name })),
                    (model) => setPrefs({ ...prefs, model }),
                    "Decision model",
                )}
            </Row>
            <Row label="How it walks the app" about="Steps: where, then which one, then what inside (107.6.1). One call: every place at once, no filters.">
                <Segmented
                    label="Mode"
                    value={prefs.mode}
                    onChange={(mode) => setPrefs({ ...prefs, mode })}
                    options={[
                        { id: "steps", label: "Steps" },
                        { id: "flat", label: "One call" },
                    ]}
                />
            </Row>
            <Row label={`Hand to Haiku under ${Math.round(prefs.threshold * 100)}%`} about="When the decision model is less sure than this on a main step, Haiku 5.5 decides the whole screen.">
                <input aria-label="Bar of confidence" type="range" min={0.3} max={0.95} step={0.05} value={prefs.threshold} onChange={(event) => setPrefs({ ...prefs, threshold: Number(event.target.value) })} className="w-44 accent-[var(--theme-accent)]" />
            </Row>
            <h2 className="mt-8 text-[16px] font-semibold">Views</h2>
            <Row label="Saved views" about="Put back the two views the demo starts with, and remove the others.">
                <Button small icon={Trash2} onClick={resetSaved}>
                    Reset
                </Button>
            </Row>
        </div>
    );
}

// ---------- the voice bar ----------

function VoiceBar({
    status,
    interim,
    listening,
    earsBy,
    earsError,
    toggle,
    typed,
    setTyped,
    submit,
    stopVoice,
}: {
    status: string;
    interim: string;
    listening: boolean;
    earsBy: string;
    earsError: string;
    toggle: () => void;
    typed: string;
    setTyped: (text: string) => void;
    submit: () => void;
    stopVoice: () => void;
}) {
    const reduce = useReducedMotion();
    const live = status === "listening" || status === "hearing";
    const label =
        status === "hearing" ? interim : status === "listening" ? "Listening…" : status === "starting" ? "Opening the mic…" : status === "deciding" ? "Finding it…" : status === "speaking" ? "Speaking" : "Hold right ⌥ to talk, or click the mic for a conversation";
    return (
        <div className="pointer-events-none absolute inset-x-0 bottom-5 z-30 flex justify-center px-6">
            <div className="pointer-events-auto flex w-full max-w-[760px] flex-col gap-2 rounded-[18px] p-2 backdrop-blur-xl" style={{ background: "color-mix(in srgb, var(--theme-raised) 88%, transparent)", boxShadow: `inset 0 0 0 1px ${n.line}, 0 18px 50px -12px rgba(0,0,0,0.7)` }}>
                <div className="flex items-center gap-3">
                    <button
                        type="button"
                        onClick={toggle}
                        aria-label={listening ? "Stop the conversation" : "Start a conversation"}
                        aria-pressed={listening}
                        className="relative flex size-11 shrink-0 items-center justify-center rounded-full"
                        style={{ background: live ? "var(--theme-accent)" : n.tint, color: live ? "#fff" : n.text }}
                    >
                        {live && !reduce ? <motion.span className="absolute inset-0 rounded-full" style={{ boxShadow: "0 0 0 2px var(--theme-accent)" }} animate={{ scale: [1, 1.35], opacity: [0.7, 0] }} transition={{ duration: 1.2, repeat: Infinity, ease: "easeOut" }} /> : null}
                        {status === "starting" || status === "deciding" ? <Loader2 size={19} className="animate-spin" /> : listening ? <Mic size={19} /> : <MicOff size={19} style={{ color: n.soft }} />}
                    </button>
                    <div className="min-w-0 flex-1">
                        <div className="truncate text-[15px]" style={{ color: status === "hearing" ? n.text : n.soft }}>
                            {label}
                        </div>
                        <div className="truncate text-[12px]" style={{ color: earsError ? tones.red.dot : n.faint }}>
                            {earsError || (earsBy ? `Ears: ${earsBy === "Azure" ? "Azure Speech, English and French" : "Chrome's speech"}` : "Ears: Azure Speech, as the own voice agent")}
                        </div>
                    </div>
                    {status === "speaking" ? (
                        <Button small tone="ghost" icon={Square} onClick={stopVoice}>
                            Stop
                        </Button>
                    ) : null}
                </div>
                <form
                    onSubmit={(event) => {
                        event.preventDefault();
                        submit();
                    }}
                    className="flex items-center gap-2 rounded-[12px] px-3"
                    style={{ background: n.tint }}
                >
                    <Keyboard size={15} style={{ color: n.faint }} />
                    <input value={typed} onChange={(event) => setTyped(event.target.value)} placeholder="Or type what you would say" className="h-9 min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]" />
                </form>
            </div>
        </div>
    );
}

// ---------- the panel: every turn, step by step ----------

const EXAMPLES = ["Put the FitFight workspaces on a board by stage", "Open the settings copy chat in the Strava workspace", "What did I ship this week?", "Which account is almost out?", "Make me a morning page with what's waiting and what shipped", "Group it by project", "Open the second one", "Go back", "Keep this view"];

function Confidence({ value }: { value: number }) {
    const tone = value >= 0.85 ? tones.green.dot : value >= 0.6 ? tones.yellow.dot : tones.red.dot;
    return (
        <span className="inline-flex items-center gap-1.5">
            <span className="h-1 w-10 overflow-hidden rounded-full" style={{ background: n.tint }}>
                <span className="block h-full rounded-full" style={{ width: `${Math.round(value * 100)}%`, background: tone }} />
            </span>
            <span className="w-8 text-right tabular-nums">{Math.round(value * 100)}%</span>
        </span>
    );
}

function TurnCard({ turn }: { turn: Turn }) {
    const d = turn.decided;
    return (
        <motion.div initial={{ opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.2, ease }} className="rounded-[10px] p-3" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            <div className="flex items-start gap-2">
                {turn.from === "voice" ? <Mic size={14} className="mt-[3px] shrink-0" style={{ color: n.soft }} /> : turn.from === "test" ? <FlaskConical size={14} className="mt-[3px] shrink-0" style={{ color: n.soft }} /> : <Keyboard size={14} className="mt-[3px] shrink-0" style={{ color: n.soft }} />}
                <span className="text-[14px] leading-[1.4]" style={{ color: n.text }}>
                    “{turn.text}”
                </span>
            </div>
            {d ? (
                <div className="mt-2.5 flex flex-col gap-2">
                    {d.trace.map((step, index) => (
                        <div key={index} className="rounded-[7px] px-2.5 py-2 text-[12px]" style={{ background: n.tint }}>
                            <div className="flex items-center gap-2">
                                <span className="font-medium" style={{ color: n.text }}>
                                    {step.label}
                                </span>
                                <span style={{ color: n.faint }}>{shortName(step.by)}</span>
                                <span className="ml-auto tabular-nums" style={{ color: n.soft }}>
                                    {step.ms} ms
                                </span>
                            </div>
                            {Object.entries(step.answers)
                                .filter(([name, answer]) => !(name.startsWith("only.") && answer.choice === "keep") && !(name === "when" && answer.choice === "keep"))
                                .map(([name, answer]) => (
                                    <div key={name} className="mt-1 flex items-center gap-2" style={{ color: n.soft }} title={answer.top.map(([key, p]) => `${key} ${Math.round(p * 100)}%`).join("\n")}>
                                        <span className="w-[74px] shrink-0 truncate" style={{ color: n.faint }}>
                                            {name.replace("only.", "only ")}
                                        </span>
                                        <span className="min-w-0 flex-1 truncate" style={{ color: n.text }}>
                                            {answer.choice}
                                        </span>
                                        <span className="shrink-0" style={{ color: n.faint }}>
                                            of {answer.options}
                                        </span>
                                        <Confidence value={answer.confidence} />
                                    </div>
                                ))}
                            {step.note ? (
                                <div className="mt-1" style={{ color: n.faint }}>
                                    {step.note}
                                </div>
                            ) : null}
                        </div>
                    ))}
                    <div className="flex flex-wrap items-center gap-x-3 gap-y-1 text-[12px]" style={{ color: n.soft }}>
                        <span className="flex items-center gap-1" style={{ color: n.text }}>
                            {d.action === "none" ? <CircleAlert size={13} /> : <Check size={13} style={{ color: tones.green.dot }} />}
                            {turn.result}
                        </span>
                        <span>
                            {d.intent} · {d.by === "haiku" ? "by Haiku" : `by ${shortName(turn.model)}`}
                            {turn.mode === "flat" ? ", one call" : ", steps"}
                        </span>
                    </div>
                    <div className="flex gap-3 text-[12px] tabular-nums" style={{ color: n.faint }}>
                        <span>Screen {turn.screenMs} ms</span>
                        {turn.voiceMs ? <span>Voice {turn.voiceMs} ms</span> : null}
                        <span>${d.cost.toFixed(5)}</span>
                    </div>
                </div>
            ) : null}
            {turn.line ? (
                <div className="mt-2.5 flex items-start gap-2 text-[13.5px] leading-[1.45]" style={{ color: n.text }}>
                    <Volume2 size={14} className="mt-[3px] shrink-0" style={{ color: "var(--theme-accent)" }} />
                    {turn.line}
                </div>
            ) : null}
            {turn.busy ? (
                <div className="mt-2 flex items-center gap-1.5 text-[12px]" style={{ color: n.faint }}>
                    <Loader2 size={12} className="animate-spin" /> {turn.busy === "deciding" ? "Finding it" : "Speaking"}
                </div>
            ) : null}
            {turn.error ? (
                <div className="mt-2 text-[12.5px]" style={{ color: tones.red.dot }}>
                    {turn.error}
                </div>
            ) : null}
        </motion.div>
    );
}

function Panel({ turns, prefs, setPrefs, openTest, clear, try: tryIt }: { turns: Turn[]; prefs: Prefs; setPrefs: (next: Prefs) => void; openTest: () => void; clear: () => void; try: (text: string) => void }) {
    const end = useRef<HTMLDivElement>(null);
    const shown = turns.filter((turn) => turn.from !== "test");
    // Braces: Chrome's scrollIntoView now returns a promise, and an effect may only return a clean-up.
    useEffect(() => {
        void end.current?.scrollIntoView({ block: "end" });
    }, [shown.length, shown.at(-1)?.line, shown.at(-1)?.decided]);
    return (
        <aside className="flex w-[360px] shrink-0 flex-col border-l" style={{ borderColor: n.line, background: "var(--theme-sheet)" }}>
            <div className="flex h-12 shrink-0 items-center gap-2 border-b px-3" style={{ borderColor: n.line }}>
                <span className="text-[14px] font-semibold">How it decided</span>
                <span className="ml-auto flex items-center gap-1">
                    <button type="button" title={prefs.speak ? "Mute the voice" : "Turn the voice on"} onClick={() => setPrefs({ ...prefs, speak: !prefs.speak })} className="flex size-7 items-center justify-center rounded-[6px] hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                        {prefs.speak ? <Volume2 size={15} /> : <VolumeX size={15} />}
                    </button>
                    <button type="button" title="Clear" onClick={clear} className="flex size-7 items-center justify-center rounded-[6px] hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                        <Trash2 size={15} />
                    </button>
                </span>
            </div>
            <div className="flex flex-col gap-2 border-b p-3" style={{ borderColor: n.line }}>
                <div className="flex items-center gap-2">
                    <select aria-label="Decision model" value={prefs.model} onChange={(event) => setPrefs({ ...prefs, model: event.target.value })} className="h-7 min-w-0 flex-1 rounded-[6px] px-1.5 text-[13px]" style={{ background: n.tint, color: n.text }}>
                        {MODELS.map((model) => (
                            <option key={model.id} value={model.id}>
                                {model.name}
                            </option>
                        ))}
                    </select>
                    <Segmented
                        label="Mode"
                        value={prefs.mode}
                        onChange={(mode) => setPrefs({ ...prefs, mode })}
                        options={[
                            { id: "steps", label: "Steps" },
                            { id: "flat", label: "One call" },
                        ]}
                    />
                </div>
                <Button small icon={FlaskConical} onClick={openTest}>
                    Run the test of 107.11
                </Button>
            </div>
            <div className="min-h-0 flex-1 overflow-y-auto p-3 [scrollbar-width:thin]">
                {shown.length ? (
                    <div className="flex flex-col gap-2.5">
                        {shown.map((turn) => (
                            <TurnCard key={turn.id} turn={turn} />
                        ))}
                        <div ref={end} />
                    </div>
                ) : (
                    <div className="flex flex-col gap-2">
                        <div className="mb-1 text-[13px] leading-[1.5]" style={{ color: n.soft }}>
                            Say or click one. Each step shows what the model saw, what it picked, how sure it was, and how long it took.
                        </div>
                        {EXAMPLES.map((example) => (
                            <button key={example} type="button" onClick={() => tryIt(example)} className="rounded-[8px] px-3 py-2 text-left text-[13.5px] hover:bg-[var(--theme-press)]" style={{ background: n.tint, color: n.text }}>
                                {example}
                            </button>
                        ))}
                    </div>
                )}
            </div>
        </aside>
    );
}

// ---------- the test sheet ----------

function median(values: number[]): number {
    if (!values.length) return 0;
    const sorted = [...values].sort((a, b) => a - b);
    return sorted[Math.floor(sorted.length / 2)];
}

function TestSheet({ runs, testing, run, close, prefs }: { runs: Record<string, { mode: Prefs["mode"]; model: string; decided?: Decided; ms: number; right: boolean }[]>; testing: boolean; run: (modes: Prefs["mode"][]) => void; close: () => void; prefs: Prefs }) {
    const all = Object.values(runs).flat();
    const summary = (["steps", "flat"] as const).map((mode) => {
        const items = all.filter((item) => item.mode === mode);
        return { mode, count: items.length, right: items.filter((item) => item.right).length, median: median(items.map((item) => item.ms)), byHaiku: items.filter((item) => item.decided?.by === "haiku").length };
    });
    return (
        <motion.div initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} className="fixed inset-0 z-50 flex items-center justify-center p-8" style={{ background: "rgba(0,0,0,0.55)" }} onClick={close}>
            <motion.div initial={{ y: 12, scale: 0.98 }} animate={{ y: 0, scale: 1 }} exit={{ y: 8, opacity: 0 }} transition={{ duration: 0.2, ease }} onClick={(event) => event.stopPropagation()} className="flex max-h-full w-full max-w-[1040px] flex-col overflow-hidden rounded-[14px]" style={{ background: "var(--theme-window)", boxShadow: `inset 0 0 0 1px ${n.line}, 0 30px 80px rgba(0,0,0,0.6)` }}>
                <div className="flex items-center gap-3 border-b px-5 py-4" style={{ borderColor: n.line }}>
                    <div>
                        <div className="text-[17px] font-semibold">The test of 107.11</div>
                        <div className="text-[13px]" style={{ color: n.soft }}>
                            {TEST.length} sentences from Home, with {shortName(prefs.model)}, under {Math.round(prefs.threshold * 100)}% to Haiku. Typed, so the ears are not timed.
                        </div>
                    </div>
                    <span className="ml-auto flex gap-2">
                        <Button small disabled={testing} onClick={() => run([prefs.mode])}>
                            Run {prefs.mode === "steps" ? "steps" : "one call"}
                        </Button>
                        <Button small tone="primary" disabled={testing} onClick={() => run(["steps", "flat"])}>
                            {testing ? "Running…" : "Compare both"}
                        </Button>
                        <button type="button" aria-label="Close" onClick={close} className="flex size-8 items-center justify-center rounded-[6px] hover:bg-[var(--theme-tint)]">
                            <X size={16} />
                        </button>
                    </span>
                </div>
                <div className="grid grid-cols-2 gap-3 border-b px-5 py-4" style={{ borderColor: n.line }}>
                    {summary.map((item) => (
                        <div key={item.mode} className="rounded-[10px] p-3" style={{ background: n.tint }}>
                            <div className="text-[13px]" style={{ color: n.soft }}>
                                {item.mode === "steps" ? "Steps (107.6.1)" : "One call, every place"}
                            </div>
                            {item.count ? (
                                <div className="mt-1 flex items-baseline gap-4">
                                    <span className="text-[26px] font-semibold tabular-nums">
                                        {item.right}/{item.count}
                                    </span>
                                    <span className="text-[13px] tabular-nums" style={{ color: n.soft }}>
                                        median {item.median} ms · {item.byHaiku} by Haiku
                                    </span>
                                </div>
                            ) : (
                                <div className="mt-1 text-[14px]" style={{ color: n.faint }}>
                                    Not run yet
                                </div>
                            )}
                        </div>
                    ))}
                </div>
                <div className="min-h-0 overflow-y-auto px-5 py-2 [scrollbar-width:thin]">
                    <table className="w-full text-[13px]">
                        <thead>
                            <tr style={{ color: n.faint }}>
                                <th className="h-8 text-left font-normal">Sentence</th>
                                <th className="w-[38%] text-left font-normal">Picked</th>
                                <th className="w-[150px] text-right font-normal">Right, time</th>
                            </tr>
                        </thead>
                        <tbody>
                            {TEST.map((item) => (
                                <tr key={item.text} className="border-t align-top" style={{ borderColor: n.line }}>
                                    <td className="py-2 pr-3" style={{ color: n.text }}>
                                        {item.text}
                                    </td>
                                    <td className="py-2 pr-3">
                                        {(runs[item.text] ?? []).map((result, index) => (
                                            <div key={index} className="truncate" style={{ color: result.right ? n.soft : tones.red.dot }} title={result.decided ? screenKeyOf(result.decided) : "failed"}>
                                                <span style={{ color: n.faint }}>{result.mode === "steps" ? "steps" : "one"} </span>
                                                {result.decided ? screenKeyOf(result.decided) : "failed"}
                                            </div>
                                        ))}
                                    </td>
                                    <td className="py-2 text-right tabular-nums">
                                        {(runs[item.text] ?? []).map((result, index) => (
                                            <div key={index} className="flex items-center justify-end gap-2">
                                                {result.decided?.by === "haiku" ? <Tag tone="purple">Haiku</Tag> : null}
                                                <span style={{ color: n.soft }}>{result.ms} ms</span>
                                                {result.right ? <Check size={14} style={{ color: tones.green.dot }} /> : <X size={14} style={{ color: tones.red.dot }} />}
                                            </div>
                                        ))}
                                    </td>
                                </tr>
                            ))}
                        </tbody>
                    </table>
                </div>
            </motion.div>
        </motion.div>
    );
}

const screenKeyOf = (decided: Decided) => (decided.action === "show" && decided.screen ? screenKey(decided.screen) : decided.action === "none" ? `${decided.intent}, nothing shown` : decided.action);

