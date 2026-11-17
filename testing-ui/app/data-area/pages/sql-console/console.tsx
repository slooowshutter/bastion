"use client";

// The console's state (one hook, shared by the five variants so a switch keeps the query) and its editor: the text
// with its colors, the caret, the completion menu under the word being typed, the signature of a function, and the
// underline with "Did you mean". The variants place these; they never re-implement them.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Lightbulb } from "lucide-react";
import { useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import { consoleHistory, dialects, type HistoryEntry } from "../../data";
import { CompletionMenu, completionKeys, ease, floatShadow, fmt, g, mono, stroke, type CompletionItem } from "../../kit";
import { askToSql, run, type Outcome } from "./engine";
import { analyze, editingStatement, formatSql, getDialect, initialLearned, keywordWords, opensAfter, problemsOf, rank, runnableStatement, signatureAt, tokenize, type DialectId, type Learned, type Problem, type Range, type Suggestion, type Token } from "./logic";
import { presets, standings, startText, type Pane } from "./presets";
import { Detail } from "./detail";

type Buffer = { text: string; caret: number };
export type HistoryItem = HistoryEntry & { id: string };
export type Shown = { outcome: Outcome; from: number };
export type Running = { id: number; sql: string; explain: boolean; started: number; ms: number; outcome: Outcome; range: Range };
export type Ask = { open: boolean; text: string; phase: "idle" | "writing" | "ready" | "error"; sql: string; note: string; error: string };

const split = (raw: string): Buffer => ({ text: raw.replace("‸", ""), caret: Math.max(0, raw.indexOf("‸")) });
/** The dialects with a connection in this workspace: Postgres runs here; BigQuery runs on the warehouse page. */
export const runsHere = (dialect: DialectId) => dialect === "postgres";

/** "Today 18:43": the time of a run, in Paris, counted from NOW when the page opened. */
function ranAtLabel(opened: number): string {
    const time = new Date(Date.parse("2026-11-15T17:42:00Z") + (Date.now() - opened));
    return `Today ${time.toLocaleTimeString("en-GB", { timeZone: "Europe/Paris", hour: "2-digit", minute: "2-digit" })}`;
}

export function useConsole(state: string | null) {
    const preset = presets[state ?? "join"] ?? presets.join;
    const [opened] = useState(() => Date.now());
    const [dialect, setDialectState] = useState<DialectId>(preset.dialect);
    const [buffers, setBuffers] = useState<Record<string, Buffer>>(() => {
        const all: Record<string, Buffer> = {};
        for (const item of dialects) all[item.id] = split(startText(item.id));
        all.postgres = split(presets.results.text);
        all[preset.dialect] = split(preset.text);
        return all;
    });
    const { text, caret } = buffers[dialect];
    const latest = useRef<Buffer>(buffers[dialect]);
    latest.current = buffers[dialect];
    const [menuOpen, setMenuOpen] = useState(preset.menu);
    const [index, setIndex] = useState(0);
    const [learned, setLearned] = useState<Learned>(initialLearned);
    const [shown, setShown] = useState<Shown | null>(() => {
        if (preset.ran === "problem") {
            const tokens = tokenize(split(preset.text).text, "postgres");
            const buffer = split(preset.text);
            const range = runnableStatement(buffer.text, tokens, buffer.caret);
            return range ? { outcome: run(buffer.text.slice(range.from, range.to)), from: range.from } : null;
        }
        return preset.ran ? { outcome: run(standings), from: 0 } : null;
    });
    const [plan, setPlan] = useState<Shown | null>(() => (preset.ran === "explain" ? { outcome: run(`EXPLAIN ANALYZE ${standings}`), from: 0 } : null));
    const [pane, setPane] = useState<Pane>(preset.pane);
    const [running, setRunning] = useState<Running | null>(null);
    const [history, setHistory] = useState<HistoryItem[]>(() => consoleHistory.map((entry, i) => ({ ...entry, id: `h${i}` })));
    const [ask, setAsk] = useState<Ask>(() => {
        if (!preset.ask) return { open: false, text: "", phase: "idle", sql: "", note: "", error: "" };
        const answer = askToSql(preset.ask);
        return "sql" in answer ? { open: true, text: preset.ask, phase: "ready", sql: answer.sql, note: answer.note, error: "" } : { open: true, text: preset.ask, phase: "error", sql: "", note: "", error: answer.error };
    });
    const [hoverProblem, setHoverProblem] = useState<Problem | null>(null);
    const leave = useRef<number | null>(null);
    /** The pointer on an underlined word shows its card; leaving it hides the card a moment later, so the pointer can reach it. */
    const pointProblem = useCallback((problem: Problem | null) => {
        if (leave.current) window.clearTimeout(leave.current);
        leave.current = null;
        if (problem) setHoverProblem(problem);
        else leave.current = window.setTimeout(() => setHoverProblem(null), 260);
    }, []);
    const holdProblem = useCallback(() => {
        if (leave.current) window.clearTimeout(leave.current);
        leave.current = null;
    }, []);
    const [dismissed, setDismissed] = useState<string | null>(null);
    const [focusTick, setFocusTick] = useState(preset.menu || preset.problem ? 1 : 0);
    const [flash, setFlash] = useState<Range | null>(null);

    const tokens = useMemo(() => tokenize(text, dialect), [text, dialect]);
    const analysis = useMemo(() => analyze(text, caret, dialect, learned), [text, caret, dialect, learned]);
    const items = useMemo(() => rank(analysis, learned), [analysis, learned]);
    const problems = useMemo(() => problemsOf(text, dialect, caret), [text, dialect, caret]);
    const signature = useMemo(() => signatureAt(text, caret, dialect), [text, caret, dialect]);
    const statement = useMemo(() => runnableStatement(text, tokens, caret), [text, tokens, caret]);
    const editing = useMemo(() => editingStatement(tokens, text.length, caret), [tokens, text.length, caret]);
    const menuVisible = menuOpen && items.length > 0 && !ask.open;
    const selected: Suggestion | null = menuVisible ? items[Math.min(index, items.length - 1)] ?? null : null;

    // The card of the underline: the one under the pointer, or the last one the caret has passed in this statement.
    const nearProblem = problems.filter((problem) => problem.to <= caret && problem.from >= editing.from - (editing.from === 0 ? 0 : 400)).pop() ?? (preset.problem ? problems[0] : undefined);
    const activeProblem = hoverProblem ?? (!menuVisible && nearProblem && dismissed !== `${nearProblem.from}:${nearProblem.word}` ? nearProblem : null);

    const update = useCallback(
        (next: Buffer) => {
            latest.current = next;
            setBuffers((previous) => ({ ...previous, [dialect]: next }));
        },
        [dialect],
    );

    /** A change typed in the editor: the menu opens after a letter or a dot, and stays open while letters come. */
    const edit = useCallback(
        (nextText: string, nextCaret: number) => {
            const before = latest.current;
            const grew = nextText.length - before.text.length;
            const inserted = grew > 0 && nextCaret - grew >= 0 ? nextText.slice(nextCaret - grew, nextCaret) : "";
            update({ text: nextText, caret: nextCaret });
            const next = analyze(nextText, nextCaret, dialect, learned);
            setIndex(0);
            setHoverProblem(null);
            if (inserted.length === 1) setMenuOpen(opensAfter(inserted, next) || (menuOpen && /[\w'`"[$]/.test(inserted) && next.items.length > 0 && next.slot.kind !== "none"));
            else if (grew < 0) setMenuOpen(menuOpen && next.items.length > 0 && (next.typed.length > 0 || next.eager));
            else setMenuOpen(false);
        },
        [dialect, learned, menuOpen, update],
    );

    /** The caret moved without typing: a click, the arrows. The menu closes. */
    const moveCaret = useCallback(
        (nextCaret: number) => {
            if (nextCaret === latest.current.caret) return;
            update({ text: latest.current.text, caret: nextCaret });
            setMenuOpen(false);
        },
        [update],
    );

    const replace = useCallback(
        (from: number, to: number, insert: string, back = 0, keepMenu = true) => {
            const nextText = text.slice(0, from) + insert + text.slice(to);
            const nextCaret = from + insert.length - back;
            update({ text: nextText, caret: nextCaret });
            setIndex(0);
            if (!keepMenu) return setMenuOpen(false);
            const next = analyze(nextText, nextCaret, dialect, learned);
            setMenuOpen(opensAfter(nextText[nextCaret - 1] ?? "", next));
        },
        [dialect, learned, text, update],
    );

    /** Tab or Return on a row: it takes the place of the typed letters, and the owner's pick is learned for them. */
    const pick = useCallback(
        (item: Suggestion) => {
            const typed = analysis.typed.toLowerCase();
            setLearned((previous) => ({ lastPick: typed ? { ...previous.lastPick, [typed]: item.label } : previous.lastPick, picks: { ...previous.picks, [item.id]: (previous.picks[item.id] ?? 0) + 1 } }));
            replace(analysis.from, analysis.to, item.insert, item.back ?? 0);
        },
        [analysis, replace],
    );

    const openMenu = useCallback(() => {
        setMenuOpen(true);
        setIndex(0);
    }, []);
    const closeMenu = useCallback(() => setMenuOpen(false), []);

    // Running ------------------------------------------------------------------------------------------------------

    const runNow = useCallback(
        (explain: boolean, sqlOverride?: string, consume = false) => {
            if (!runsHere(dialect) || running) return;
            const range = sqlOverride ? { from: -1, to: -1 } : statement;
            if (!range) return;
            let sql = sqlOverride ?? text.slice(range.from, range.to);
            if (explain && !/^\s*explain/i.test(sql)) sql = `EXPLAIN ANALYZE ${sql}`;
            const outcome = run(sql);
            setMenuOpen(false);
            if (consume && !sqlOverride) {
                // Like a message sent from the composer: the statement leaves the editor and becomes a cell above it.
                let end = range.to;
                while (end < text.length && /[\s;]/.test(text[end])) end++;
                const rest = (text.slice(0, range.from) + text.slice(end)).replace(/\s+$/, "");
                const nextText = rest ? `${rest}\n\n` : "";
                update({ text: nextText, caret: nextText.length });
                setRunning({ id: Date.now(), sql, explain, started: Date.now(), ms: outcome.ms, outcome, range: { from: -1, to: -1 } });
                setFlash(null);
                return;
            }
            setRunning({ id: Date.now(), sql, explain, started: Date.now(), ms: outcome.ms, outcome, range });
            setFlash(sqlOverride ? null : range);
        },
        [dialect, running, statement, text, update],
    );
    useEffect(() => {
        if (!running) return;
        const left = Math.max(60, running.ms - (Date.now() - running.started));
        const id = window.setTimeout(() => {
            const outcome = running.outcome;
            const offset = running.range.from < 0 ? -1 : running.explain && !/^\s*explain/i.test(text.slice(running.range.from, running.range.to)) ? running.range.from - "EXPLAIN ANALYZE ".length : running.range.from;
            if (outcome.kind === "plan") {
                setPlan({ outcome, from: offset });
                setPane("plan");
            } else {
                setShown({ outcome, from: offset });
                setPane("results");
            }
            const rows = outcome.kind === "rows" ? outcome.result.rows.length : outcome.kind === "plan" ? outcome.plan.nodes[0]?.rows ?? null : outcome.kind === "write" ? Number(outcome.message.split(" ").pop()) : null;
            setHistory((previous) => [{ id: `run${running.id}`, sql: running.sql, ranAt: ranAtLabel(opened), ms: outcome.ms, rows, by: "owner", error: outcome.kind === "error" ? outcome.message : undefined }, ...previous]);
            setRunning(null);
            setFlash(null);
        }, left);
        return () => window.clearTimeout(id);
    }, [opened, running, text]);

    /** Stop sends Postgres's cancel request (12.3). */
    const stop = useCallback(() => {
        if (!running) return;
        const after = Date.now() - running.started;
        setShown({ outcome: { kind: "error", sql: running.sql, message: "canceling statement due to user request", hint: `Stopped after ${fmt.ms(after)}. Postgres cancelled the statement: nothing was read into the grid and nothing changed.`, ms: after }, from: running.range.from });
        setHistory((previous) => [{ id: `run${running.id}`, sql: running.sql, ranAt: ranAtLabel(opened), ms: after, rows: null, by: "owner", error: `Stopped after ${fmt.ms(after)}` }, ...previous]);
        setRunning(null);
        setFlash(null);
        setPane("results");
    }, [opened, running]);

    // A statement that was running when the page opened (?state=running).
    const startedOnce = useRef(false);
    useEffect(() => {
        if (!preset.running || startedOnce.current) return;
        startedOnce.current = true;
        runNow(false);
    }, [preset.running, runNow]);

    // Ask in words ------------------------------------------------------------------------------------------------------

    const openAsk = useCallback(() => {
        if (!runsHere(dialect)) return;
        setMenuOpen(false);
        setAsk((previous) => ({ ...previous, open: true, phase: previous.phase === "writing" ? "writing" : previous.sql ? "ready" : "idle" }));
    }, [dialect]);
    const closeAsk = useCallback(() => {
        setAsk((previous) => ({ ...previous, open: false }));
        setFocusTick((tick) => tick + 1);
    }, []);
    const setAskText = useCallback((value: string) => setAsk((previous) => ({ ...previous, text: value, phase: previous.phase === "writing" ? "writing" : "idle", sql: "", note: "", error: "" })), []);
    const submitAsk = useCallback(
        (sentence?: string) => {
            const value = (sentence ?? ask.text).trim();
            if (!value) return;
            setAsk((previous) => ({ ...previous, text: value, phase: "writing", sql: "", note: "", error: "" }));
            window.setTimeout(() => {
                const answer = askToSql(value);
                setAsk((previous) => (previous.text !== value ? previous : "sql" in answer ? { ...previous, phase: "ready", sql: answer.sql, note: answer.note } : { ...previous, phase: "error", error: answer.error }));
            }, 900);
        },
        [ask.text],
    );
    /** The SQL lands in the editor, as a new statement, and never runs by itself (12.7, point 6). */
    const place = useCallback(
        (sql: string) => {
            const current = text.slice(editing.from, editing.to).trim();
            if (!current) {
                const lead = editing.from > 0 && !text.slice(0, caret).endsWith("\n\n") ? (text.slice(0, caret).endsWith("\n") ? "\n" : "\n\n") : "";
                const insert = `${lead}${sql}`;
                update({ text: text.slice(0, caret) + insert + text.slice(caret), caret: caret + insert.length });
            } else {
                const base = text.replace(/\s+$/, "");
                const joined = `${base}${base.endsWith(";") ? "" : ";"}\n\n${sql}`;
                update({ text: joined, caret: joined.length });
            }
            setMenuOpen(false);
            setFocusTick((tick) => tick + 1);
        },
        [caret, editing, text, update],
    );
    const acceptAsk = useCallback(() => {
        if (ask.phase !== "ready") return;
        place(ask.sql);
        setAsk({ open: false, text: "", phase: "idle", sql: "", note: "", error: "" });
    }, [ask, place]);

    // Format, fix, dialect ------------------------------------------------------------------------------------------------

    const format = useCallback(() => {
        if (!statement) return;
        const formatted = formatSql(text.slice(statement.from, statement.to), dialect).replace(/;$/, "");
        update({ text: text.slice(0, statement.from) + formatted + text.slice(statement.to), caret: statement.from + formatted.length });
        setMenuOpen(false);
    }, [dialect, statement, text, update]);

    const fix = useCallback(
        (problem: Problem) => {
            if (!problem.suggestion) return;
            const nextText = text.slice(0, problem.from) + problem.suggestion + text.slice(problem.to);
            const shift = problem.suggestion.length - (problem.to - problem.from);
            update({ text: nextText, caret: caret > problem.from ? caret + shift : caret });
            setHoverProblem(null);
            setMenuOpen(false);
            setFocusTick((tick) => tick + 1);
        },
        [caret, text, update],
    );
    const dismissProblem = useCallback(() => {
        if (activeProblem) setDismissed(`${activeProblem.from}:${activeProblem.word}`);
        setHoverProblem(null);
    }, [activeProblem]);

    const setDialect = useCallback((id: DialectId) => {
        setDialectState(id);
        setMenuOpen(false);
        setAsk((previous) => ({ ...previous, open: false }));
        setHoverProblem(null);
    }, []);

    /** A statement that already ran leaves the composer of the notebook: it lives above, as a cell. */
    const trimRan = useCallback(
        (sql: string) => {
            const current = latest.current;
            if (!current.text.startsWith(sql)) return;
            let end = sql.length;
            while (end < current.text.length && /[\s;]/.test(current.text[end])) end++;
            update({ text: current.text.slice(end), caret: Math.max(0, current.caret - end) });
        },
        [update],
    );

    /** A name from the schema tree, written at the caret. */
    const insert = useCallback(
        (value: string) => {
            const before = text.slice(0, caret);
            const space = before && !/[\s(.,]$/.test(before) ? " " : "";
            update({ text: before + space + value + text.slice(caret), caret: caret + space.length + value.length });
            setMenuOpen(false);
            setFocusTick((tick) => tick + 1);
        },
        [caret, text, update],
    );

    const showAt = useCallback(
        (offset: number) => {
            update({ text, caret: Math.max(0, Math.min(text.length, offset)) });
            setMenuOpen(false);
            setFocusTick((tick) => tick + 1);
        },
        [text, update],
    );

    const onKeyDown = useCallback(
        (event: React.KeyboardEvent<HTMLTextAreaElement>) => {
            if (completionKeys(event, { open: menuVisible, count: items.length, index: Math.min(index, items.length - 1), setIndex, pick: () => selected && pick(selected), close: closeMenu, openMenu })) return;
            const meta = event.metaKey || event.ctrlKey;
            const key = event.key.toLowerCase();
            if (meta && event.key === "Enter") {
                event.preventDefault();
                runNow(false);
            } else if (meta && key === "e") {
                event.preventDefault();
                runNow(true);
            } else if (meta && key === "k") {
                event.preventDefault();
                openAsk();
            } else if (meta && event.key === ".") {
                event.preventDefault();
                stop();
            } else if (event.shiftKey && event.altKey && event.code === "KeyF") {
                event.preventDefault();
                format();
            } else if (event.key === "Escape") {
                if (running) stop();
                else dismissProblem();
            } else if (event.key === "Tab" && !event.shiftKey && !meta) {
                event.preventDefault();
                replace(caret, caret, "    ", 0, false);
            } else if (event.key === "ArrowLeft" || event.key === "ArrowRight" || event.key === "Home" || event.key === "End") setMenuOpen(false);
        },
        [caret, closeMenu, dismissProblem, format, index, items.length, menuVisible, openAsk, openMenu, pick, replace, runNow, running, selected, stop],
    );

    return {
        dialect,
        setDialect,
        text,
        caret,
        tokens,
        analysis,
        items,
        index: Math.min(index, Math.max(0, items.length - 1)),
        setIndex,
        menuVisible,
        selected,
        pick,
        openMenu,
        closeMenu,
        edit,
        moveCaret,
        onKeyDown,
        problems,
        activeProblem,
        setHoverProblem,
        pointProblem,
        holdProblem,
        fix,
        dismissProblem,
        signature,
        statement,
        flash,
        shown,
        plan,
        pane,
        setPane,
        running,
        runNow,
        stop,
        history,
        place,
        ask,
        openAsk,
        closeAsk,
        setAskText,
        submitAsk,
        acceptAsk,
        format,
        showAt,
        insert,
        trimRan,
        focusTick,
        runsHere: runsHere(dialect),
    };
}
export type ConsoleState = ReturnType<typeof useConsole>;

// Colors of the code: Vitesse Dark with names in sky, the code colors of Graphite ------------------------------------------

export const code = {
    keyword: "#4D9375",
    fn: "#80A665",
    string: "#C98A7D",
    number: "#4C9A91",
    operator: "#CB7676",
    punct: "#7D7B75",
    comment: "#758575",
    quoted: "#6AA8C4",
    type: "#5DA994",
    name: "#DBD7CA",
};

function colorOf(token: Token, next: Token | undefined, previous: Token | undefined): string {
    switch (token.kind) {
        case "comment":
            return code.comment;
        case "string":
            return code.string;
        case "number":
            return code.number;
        case "quoted":
            return code.quoted;
        case "op":
            return token.text === "*" ? code.name : code.operator;
        case "punct":
            return code.punct;
        case "word":
            if (previous?.text === "::") return code.type;
            if (next?.text === "(") return code.fn;
            return keywordWords.has(token.text.toUpperCase()) ? code.keyword : code.name;
        default:
            return code.name;
    }
}

/** The text of a query, colored: for the editor's layer, the history and the previews. */
export function SqlText({ text, dialect, problems = [] }: { text: string; dialect: DialectId; problems?: Problem[] }) {
    const tokens = useMemo(() => tokenize(text, dialect), [text, dialect]);
    const significant = tokens.filter((token) => token.kind !== "space" && token.kind !== "comment");
    return (
        <>
            {tokens.map((token) => {
                if (token.kind === "space") return token.text;
                const at = significant.indexOf(token);
                const wrong = problems.some((problem) => token.from < problem.to && token.to > problem.from);
                return (
                    <span
                        key={token.from}
                        className={wrong ? "underline decoration-wavy decoration-[1px] underline-offset-[4px]" : undefined}
                        style={{ color: colorOf(token, significant[at + 1], significant[at - 1]), textDecorationColor: wrong ? "rgba(229,133,123,0.85)" : undefined }}
                    >
                        {token.text}
                    </span>
                );
            })}
        </>
    );
}

// The editor -----------------------------------------------------------------------------------------------------------

function lineCol(text: string, offset: number): { line: number; col: number } {
    const before = text.slice(0, offset);
    const line = before.split("\n").length - 1;
    return { line, col: offset - (before.lastIndexOf("\n") + 1) };
}

export type DetailPlace = "beside" | "below" | "docked";

/**
 * The SQL editor: a textarea over its colored layer, so typing is native and the colors follow. The menu, the signature
 * and the card of the underline float on the window, at the word they are about, so a panel's edge never cuts them.
 */
export function SqlEditor({
    c,
    numbers = true,
    size = 13,
    leading = 21,
    padX = 20,
    padY = 16,
    detail = "beside",
    bulbs = false,
    grow = false,
    minLines = 3,
    maxLines = 14,
    placeholder,
    composer = false,
    className = "",
}: {
    c: ConsoleState;
    /** The notebook's composer: a run sends the statement up, like a message. */
    composer?: boolean;
    numbers?: boolean;
    size?: number;
    leading?: number;
    padX?: number;
    padY?: number;
    detail?: DetailPlace;
    bulbs?: boolean;
    grow?: boolean;
    minLines?: number;
    maxLines?: number;
    placeholder?: string;
    className?: string;
}) {
    const area = useRef<HTMLTextAreaElement>(null);
    const layer = useRef<HTMLPreElement>(null);
    const box = useRef<HTMLDivElement>(null);
    const [charWidth, setCharWidth] = useState(size * 0.6);
    const [scroll, setScroll] = useState({ top: 0, left: 0 });
    const [frame, setFrame] = useState<{ left: number; top: number; width: number; height: number } | null>(null);
    const lines = c.text.split("\n").length;
    const gutter = numbers ? Math.max(2, String(lines).length) * charWidth + 26 : bulbs ? 22 : 0;

    // The width of one letter of the code font, for the caret's place.
    useLayoutEffect(() => {
        const element = area.current;
        if (!element) return;
        const measure = () => {
            const style = getComputedStyle(element);
            const canvas = document.createElement("canvas").getContext("2d");
            if (!canvas) return;
            canvas.font = `${style.fontWeight} ${size}px ${style.fontFamily}`;
            setCharWidth(canvas.measureText("x".repeat(64)).width / 64);
        };
        measure();
        void document.fonts?.ready.then(measure);
    }, [size]);

    // Where the editor is on the window, for the floating parts.
    useLayoutEffect(() => {
        const element = box.current;
        if (!element) return;
        const read = () => {
            const rect = element.getBoundingClientRect();
            setFrame((previous) => (previous && previous.left === rect.left && previous.top === rect.top && previous.width === rect.width && previous.height === rect.height ? previous : { left: rect.left, top: rect.top, width: rect.width, height: rect.height }));
        };
        read();
        const observer = new ResizeObserver(read);
        observer.observe(element);
        window.addEventListener("resize", read);
        window.addEventListener("scroll", read, true);
        return () => {
            observer.disconnect();
            window.removeEventListener("resize", read);
            window.removeEventListener("scroll", read, true);
        };
    }, []);

    // The caret follows the state after a pick, a fix or a format.
    useLayoutEffect(() => {
        const element = area.current;
        if (!element) return;
        if (element.selectionStart !== c.caret || element.selectionEnd !== c.caret) {
            if (document.activeElement === element || c.focusTick) element.setSelectionRange(c.caret, c.caret);
        }
    }, [c.caret, c.text, c.focusTick]);
    useEffect(() => {
        const element = area.current;
        if (!c.focusTick || !element) return;
        element.focus({ preventScroll: true });
        element.setSelectionRange(c.caret, c.caret);
        // The caret's line in view.
        const { line } = lineCol(c.text, c.caret);
        const y = padY + line * leading;
        if (y < element.scrollTop || y + leading > element.scrollTop + element.clientHeight) element.scrollTop = Math.max(0, y - element.clientHeight / 2);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [c.focusTick]);

    const sync = () => {
        const element = area.current;
        if (!element) return;
        if (layer.current) {
            layer.current.scrollTop = element.scrollTop;
            layer.current.scrollLeft = element.scrollLeft;
        }
        setScroll({ top: element.scrollTop, left: element.scrollLeft });
    };
    useLayoutEffect(sync, [c.text]);

    const point = (offset: number) => {
        const { line, col } = lineCol(c.text, offset);
        return { x: padX + gutter + col * charWidth - scroll.left, y: padY + line * leading - scroll.top, line };
    };
    const offsetAt = (x: number, y: number): number | null => {
        const line = Math.floor((y - padY + scroll.top) / leading);
        const col = Math.round((x - padX - gutter + scroll.left) / charWidth);
        const rows = c.text.split("\n");
        if (line < 0 || line >= rows.length || col < 0) return null;
        const start = rows.slice(0, line).reduce((sum, row) => sum + row.length + 1, 0);
        return start + Math.min(col, rows[line].length);
    };

    const height = grow ? Math.min(maxLines, Math.max(minLines, lines)) * leading + padY * 2 : undefined;
    const statementLines = c.statement ? { first: lineCol(c.text, c.statement.from).line, last: lineCol(c.text, c.statement.to).line } : null;
    const runningLines = c.flash ? { first: lineCol(c.text, c.flash.from).line, last: lineCol(c.text, c.flash.to).line } : null;
    const marked = runningLines ?? statementLines;

    return (
        <div ref={box} className={`relative min-h-0 ${grow ? "" : "h-full"} ${className}`} style={{ height }}>
            {numbers || bulbs ? (
                <div aria-hidden className="pointer-events-none absolute inset-y-0 left-0 overflow-hidden" style={{ width: gutter + padX * 0.4 }}>
                    <div style={{ transform: `translateY(${padY - scroll.top}px)` }}>
                        {marked ? (
                            <span
                                className={`absolute left-[7px] w-[2px] rounded-full ${c.running ? "ide-pulse" : ""}`}
                                style={{ top: marked.first * leading + 3, height: (marked.last - marked.first + 1) * leading - 6, background: c.running ? g.apricot : "rgba(255,255,255,0.14)" }}
                            />
                        ) : null}
                        {numbers
                            ? Array.from({ length: lines }, (_, line) => (
                                  <div key={line} className={`${mono} pr-3 text-right tabular-nums`} style={{ height: leading, lineHeight: `${leading}px`, fontSize: size - 1.5, color: marked && line >= marked.first && line <= marked.last ? g.mute : g.faint, width: gutter }}>
                                      {line + 1}
                                  </div>
                              ))
                            : null}
                    </div>
                </div>
            ) : null}
            {bulbs
                ? c.problems.map((problem) => {
                      const { y } = point(problem.from);
                      return (
                          <button
                              key={`${problem.from}${problem.word}`}
                              type="button"
                              aria-label={`${problem.message}. Show the fix`}
                              title={problem.message}
                              onMouseDown={(event) => event.preventDefault()}
                              onClick={() => c.setHoverProblem(problem)}
                              className="absolute z-[2] flex size-[18px] items-center justify-center rounded-[5px] transition-colors duration-150 hover:bg-[var(--tint)]"
                              style={{ left: numbers ? 2 : 3, top: y + (leading - 18) / 2, color: g.apricot }}
                          >
                              <Lightbulb size={12} strokeWidth={stroke} aria-hidden />
                          </button>
                      );
                  })
                : null}
            <pre
                ref={layer}
                aria-hidden
                className={`${mono} pointer-events-none absolute inset-0 m-0 overflow-hidden whitespace-pre`}
                style={{ padding: `${padY}px ${padX}px ${padY}px ${padX + gutter}px`, fontSize: size, lineHeight: `${leading}px`, tabSize: 4, color: code.name }}
            >
                <SqlText text={c.text} dialect={c.dialect} problems={c.problems} />
                {"\n"}
            </pre>
            {!c.text && placeholder ? (
                <div aria-hidden className={`${mono} pointer-events-none absolute`} style={{ left: padX + gutter, top: padY, fontSize: size, lineHeight: `${leading}px`, color: g.faint }}>
                    {placeholder}
                </div>
            ) : null}
            <textarea
                ref={area}
                value={c.text}
                aria-label="SQL"
                aria-autocomplete="list"
                aria-expanded={c.menuVisible}
                aria-haspopup="listbox"
                spellCheck={false}
                autoCapitalize="off"
                autoComplete="off"
                autoCorrect="off"
                wrap="off"
                onChange={(event) => c.edit(event.target.value, event.target.selectionStart)}
                onSelect={(event) => {
                    const element = event.currentTarget;
                    if (element.selectionStart === element.selectionEnd) c.moveCaret(element.selectionStart);
                }}
                onKeyDown={(event) => {
                    const key = event.key.toLowerCase();
                    if (composer && (event.metaKey || event.ctrlKey) && (event.key === "Enter" || key === "e") && !c.menuVisible) {
                        event.preventDefault();
                        c.runNow(key === "e", undefined, true);
                        return;
                    }
                    c.onKeyDown(event);
                }}
                onScroll={sync}
                onBlur={() => c.closeMenu()}
                onMouseMove={(event) => {
                    if (!c.problems.length) return;
                    const rect = event.currentTarget.getBoundingClientRect();
                    const offset = offsetAt(event.clientX - rect.left, event.clientY - rect.top);
                    c.pointProblem(offset === null ? null : c.problems.find((item) => offset >= item.from && offset <= item.to) ?? null);
                }}
                onMouseLeave={() => c.pointProblem(null)}
                className={`${mono} absolute inset-0 m-0 block h-full w-full resize-none overflow-auto whitespace-pre bg-transparent outline-none [scrollbar-width:thin]`}
                style={{ padding: `${padY}px ${padX}px ${padY}px ${padX + gutter}px`, fontSize: size, lineHeight: `${leading}px`, tabSize: 4, color: "transparent", caretColor: g.text, WebkitTextFillColor: "transparent" }}
            />
            {frame ? <Floating c={c} frame={frame} point={point} leading={leading} detail={detail} size={size} /> : null}
        </div>
    );
}

/** The menu, the signature and the card of the underline, on the window, next to the word. */
function Floating({ c, frame, point, leading, detail, size }: { c: ConsoleState; frame: { left: number; top: number; width: number; height: number }; point: (offset: number) => { x: number; y: number; line: number }; leading: number; detail: DetailPlace; size: number }) {
    const reduced = useReducedMotion();
    const items: CompletionItem[] = useMemo(
        () => c.items.map((item) => ({ id: item.id, kind: item.kind, label: item.label, insert: item.insert, fact: item.fact, indexed: item.indexed, why: item.why, detail: item.info && detail === "beside" ? <Detail info={item.info} dialect={c.dialect} /> : undefined })),
        [c.items, c.dialect, detail],
    );
    if (typeof window === "undefined") return null;
    const viewW = window.innerWidth;
    const viewH = window.innerHeight;
    const word = point(c.analysis.from);
    const caretPoint = point(c.caret);
    const insideView = caretPoint.y >= -4 && caretPoint.y <= frame.height - leading + 4;
    const menuWidth = 340 + (detail === "beside" ? 266 : 0);
    const rows = Math.min(c.items.length, 9);
    const menuHeight = rows * 30 + 8 + (c.selected?.why ? 29 : 0) + (detail === "below" && c.selected?.info ? 180 : 0);
    // The label's letters line up with the word: the row's icon sits to the left of it.
    let left = frame.left + word.x - 34;
    const fitsBeside = viewW - 16 >= menuWidth;
    if (left + (fitsBeside ? menuWidth : 340) > viewW - 8) left = Math.max(8, viewW - 8 - (fitsBeside ? menuWidth : 340));
    left = Math.max(8, left);
    const lineTop = frame.top + caretPoint.y;
    const below = lineTop + leading + 4;
    const up = below + Math.min(menuHeight, 330) > viewH - 8 && lineTop - 4 - Math.min(menuHeight, 330) > 8;
    const signatureAbove = !up;
    const sig = c.signature;
    const sigPoint = sig ? point(sig.at) : null;
    const problem = c.activeProblem;
    const problemPoint = problem ? point(problem.from) : null;
    return (
        <>
            {c.menuVisible && insideView ? (
                <div className="fixed z-[120]" style={{ left, ...(up ? { bottom: viewH - lineTop + 4 } : { top: below }), ...{ fontSize: 13 } }}>
                    <motion.div initial={reduced ? false : { opacity: 0, y: up ? 3 : -3 }} animate={{ opacity: 1, y: 0 }} transition={{ duration: 0.12, ease }} className={`flex ${up && detail === "below" ? "flex-col-reverse" : "flex-col"} gap-1.5`}>
                        <CompletionMenu items={items} index={c.index} typed={c.analysis.typed} onPick={(item) => {
                            const chosen = c.items.find((candidate) => candidate.id === item.id);
                            if (chosen) c.pick(chosen);
                        }} onHover={c.setIndex} side={detail === "beside" && fitsBeside} />
                        {detail === "below" && c.selected?.info ? (
                            <div className="w-[340px] rounded-[11px] p-3 text-[12.5px] leading-[1.5]" style={{ background: g.menu, boxShadow: floatShadow, color: g.soft }} onMouseDown={(event) => event.preventDefault()}>
                                <Detail info={c.selected.info} dialect={c.dialect} />
                            </div>
                        ) : null}
                    </motion.div>
                </div>
            ) : null}
            {sig && sigPoint && insideView && (!c.menuVisible || c.analysis.slot.kind === "args") ? (
                <div
                    role="tooltip"
                    className="pointer-events-none fixed z-[121] max-w-[520px] rounded-[9px] px-3 py-2 text-[12.5px] leading-[1.45]"
                    style={{ left: Math.max(8, Math.min(viewW - 528, frame.left + sigPoint.x - 12)), ...(signatureAbove ? { bottom: viewH - (frame.top + caretPoint.y) + 6 } : { top: frame.top + caretPoint.y + leading + 6 }), background: g.menu, boxShadow: floatShadow }}
                >
                    <div className={mono} style={{ fontSize: size - 0.5, color: g.soft }}>
                        <span style={{ color: code.fn }}>{sig.name}</span>(
                        {sig.args.map((arg, i) => (
                            <span key={i}>
                                {i ? ", " : ""}
                                <span style={i === sig.active ? { color: g.text, fontWeight: 600 } : undefined}>{arg}</span>
                            </span>
                        ))}
                        ) <span style={{ color: g.mute }}>returns</span> <span style={{ color: code.type }}>{sig.returns}</span>
                    </div>
                    <div className="mt-0.5 text-[12px]" style={{ color: g.mute }}>
                        {sig.doc}
                    </div>
                </div>
            ) : null}
            <AnimatePresence>
                {problem && problemPoint && !c.menuVisible && problemPoint.y >= -4 && problemPoint.y <= frame.height ? (
                    <motion.div
                        key={`${problem.from}${problem.word}`}
                        role="status"
                        initial={reduced ? false : { opacity: 0, y: -3 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0 }}
                        transition={{ duration: 0.12, ease }}
                        onMouseDown={(event) => event.preventDefault()}
                        onMouseEnter={c.holdProblem}
                        onMouseLeave={() => c.pointProblem(null)}
                        className="fixed z-[119] flex max-w-[440px] items-center gap-3 rounded-[10px] py-1.5 pl-3 pr-1.5 text-[12.5px]"
                        style={{ left: Math.max(8, Math.min(viewW - 448, frame.left + problemPoint.x - 12)), top: frame.top + problemPoint.y + leading + 4, background: g.menu, boxShadow: floatShadow }}
                    >
                        <span className="min-w-0" style={{ color: g.soft }}>
                            <span className={mono} style={{ color: g.red }}>
                                {problem.word}
                            </span>{" "}
                            {problem.message.slice(problem.word.length + 1)}.
                            {problem.suggestion ? (
                                <>
                                    {" "}
                                    Did you mean{" "}
                                    <span className={mono} style={{ color: g.text }}>
                                        {problem.suggestion}
                                    </span>
                                    ?
                                </>
                            ) : null}
                        </span>
                        {problem.suggestion ? (
                            <button type="button" onClick={() => c.fix(problem)} className="flex h-7 shrink-0 items-center gap-1.5 rounded-[7px] bg-white/[0.08] px-2.5 text-[12.5px] font-medium transition-colors duration-150 hover:bg-white/[0.13]" style={{ color: g.text }}>
                                Use {problem.suggestion}
                            </button>
                        ) : null}
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </>
    );
}

/** The SQL of a dialect's preview, for screens that show its quoting. */
export const quoteExample = (dialect: DialectId) => {
    const quote = getDialect(dialect).quote;
    return dialect === "bigquery" ? "`project.dataset.table`" : `${quote[0]}name${quote[1]}`;
};
