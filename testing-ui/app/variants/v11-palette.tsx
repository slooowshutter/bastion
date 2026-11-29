"use client";

// The command palette (⌘P, ⇧⌘P) and the Settings window (⌘,) of Graphite Dock (v11).
// ⌘P finds a file. Typed first, ">" runs a command or changes any setting, ":" goes to a line,
// "@" goes to a symbol of the open file, and "?" lists these. The Settings window follows the
// layout of the Claude app's settings: a search, sections down the side, rows on the right.
// Settings live in one small store outside React (useSyncExternalStore), so any panel can read
// them, including the ones the docking library draws through its own portals.

import { setLayout, useLayout } from "../notion-layout/store";
import { Fragment, useEffect, useLayoutEffect, useMemo, useRef, useState, useSyncExternalStore, type CSSProperties, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, MotionConfig, motion, useReducedMotion } from "framer-motion";
import { AtSign, Braces, Check, ChevronsUpDown, CircleHelp, CornerDownLeft, Database, FileCode, FileText, Hash, Laptop, Lock, Monitor, RotateCcw, Search, Settings2, X } from "lucide-react";
import { hosts, workspaces, type Effort } from "../shared/data";
import { customSyntax, highlight, tokenDefaults, tokenSample, type Syntax, type TokenRole } from "../shared/highlight";
import { lookOf, readColor, resetCode, resetCustoms, resetTheme, setCodeColor, setThemeSetting, surfacesOf, themeSetting, themes, toHex6, useCustoms, useThemeLook } from "./theme-explorer";
import { useIde } from "../shared/ide-state";
import { baseName, dirName, useDismiss } from "../shared/parts";
import {
    allowList,
    claudeAccounts,
    initialOf,
    installedAgents,
    labelOf,
    loadHistorySize,
    machines,
    repos,
    sectionGroups,
    sectionOf,
    sections,
    settingById,
    settings,
    subAgents,
    usageByWorkspace,
    workspaceCount,
    type Choice,
    type SectionId,
    type Setting,
    type Value,
} from "./v11-settings";
import { StatusBar } from "./statusbar";
import { VaultSection } from "./v11-vault";
import { catalog, itemKey, presets } from "./statusbar/catalog";

// The Graphite palette of v11, plus the one blue of the Claude app's settings (switches, bars, matched letters).
export const c = {
    window: "var(--theme-window, #161615)",
    dialog: "var(--theme-sheet, #212120)",
    menu: "var(--theme-menu, #2A2A29)",
    field: "var(--theme-tint, rgba(255,255,255,0.05))",
    line: "var(--theme-line, rgba(255,255,255,0.07))",
    tint: "var(--theme-tint, rgba(255,255,255,0.045))",
    press: "var(--theme-press, rgba(255,255,255,0.08))",
    text: "var(--theme-text, #EDECEA)",
    soft: "var(--theme-soft, #A9A8A4)",
    mute: "var(--theme-mute, #908F89)",
    faint: "var(--theme-faint, #63625E)",
    ink: "var(--theme-ink, #1A1A19)",
    green: "#7BC58F",
    blue: "#4F86EC",
    match: "#9DBDFF",
};
export const stroke = 1.6;
const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const shadow = "0 0 0 1px rgba(255,255,255,0.08), 0 32px 64px -20px rgba(8,8,6,0.92), 0 8px 18px -8px rgba(8,8,6,0.6)";

// The store ---------------------------------------------------------------------------------------------

type Store = {
    values: Record<string, Value>;
    /** Entries of the allow list that the owner removed. */
    removed: string[];
    /** Command ids, newest first, for "Recently used". */
    recent: string[];
    /** A choice shown live while the owner moves through a list in the palette. */
    preview: { id: string; value: Value } | null;
    palette: { text: string; key: number } | null;
    dialog: { section: SectionId; focus?: string; key: number } | null;
    toast: { text: string; key: number } | null;
};

const STORE_KEY = "testing-ui.v11.settings";
const listeners = new Set<() => void>();
let store: Store | null = null;

function current(): Store {
    if (store) return store;
    let saved: Partial<Store> = {};
    try {
        saved = JSON.parse(localStorage.getItem(STORE_KEY) ?? "{}") as Partial<Store>;
    } catch (error) {
        console.warn("The saved settings could not be read, so the defaults are used.", error);
    }
    store = { values: saved.values ?? {}, removed: saved.removed ?? [], recent: saved.recent ?? [], preview: null, palette: null, dialog: null, toast: null };
    return store;
}

function update(change: (state: Store) => Partial<Store>) {
    const next = { ...current(), ...change(current()) };
    store = next;
    localStorage.setItem(STORE_KEY, JSON.stringify({ values: next.values, removed: next.removed, recent: next.recent }));
    listeners.forEach((listener) => listener());
}

function subscribe(listener: () => void) {
    listeners.add(listener);
    return () => listeners.delete(listener);
}

const useStore = () => useSyncExternalStore(subscribe, current, current);

export const openPalette = (text = "") => update(() => ({ palette: { text, key: Date.now() }, dialog: null, preview: null }));
export const openSettings = (section: SectionId = "appearance", focus?: string) => update(() => ({ dialog: { section, focus, key: Date.now() }, palette: null, preview: null }));
const closePalette = () => update(() => ({ palette: null, preview: null }));
/** Closes the palette and the Settings window, whichever is open. */
export const closeOverlays = () => (current().palette || current().dialog ? update(() => ({ palette: null, dialog: null, preview: null })) : undefined);
const closeSettings = () => update(() => ({ dialog: null }));
export const say = (text: string) => update(() => ({ toast: { text, key: Date.now() } }));
const setPreview = (preview: Store["preview"]) => update(() => ({ preview }));
const remember = (id: string) => update((state) => ({ recent: [id, ...state.recent.filter((item) => item !== id)].slice(0, 6) }));

/** Reads and writes settings. The model and the effort are the shared ones of the composer; the theme's are the theme store's. */
export function useSettings() {
    const state = useStore();
    const { workspace, model, setModel, effort, setEffort } = useIde();
    const look = useThemeLook();
    const { code } = useCustoms();
    const layout = useLayout();
    const get = (id: string, repo = workspace.repo): Value => {
        if (id === "appearance.layout") return layout;
        if (id === "chat.model") return model.id;
        if (id === "chat.effort") return effort;
        if (state.preview?.id === id) return state.preview.value;
        if (id.startsWith("theme.")) return themeSetting(id, look).value;
        if (id.startsWith("code.")) {
            const role = id.slice(5) as TokenRole;
            return code[role] ?? toHex6(tokenDefaults(get("appearance.syntax") as Syntax)[role]);
        }
        const setting = settingById.get(id);
        if (!setting) return "";
        // A saved choice that is no longer offered (an older list of options) falls back to the default.
        const saved = state.values[setting.project ? `${id}@${repo}` : id];
        const valid = saved !== undefined && (setting.kind !== "choice" || setting.options.some((option) => option.value === saved));
        return valid ? saved : initialOf(setting, repo);
    };
    const set = (id: string, value: Value, repo = workspace.repo) => {
        if (id === "appearance.layout") return setLayout(value === "notion" ? "notion" : "classic");
        if (id === "chat.model") return setModel(String(value));
        if (id === "chat.effort") return setEffort(value as Effort);
        if (id.startsWith("theme.")) return setThemeSetting(id, String(value));
        if (id.startsWith("code.")) {
            const color = readColor(String(value));
            const role = id.slice(5) as TokenRole;
            if (color) setCodeColor(role, color === toHex6(tokenDefaults(get("appearance.syntax") as Syntax)[role]) ? undefined : color);
            return;
        }
        const key = settingById.get(id)?.project ? `${id}@${repo}` : id;
        update((now) => ({ values: { ...now.values, [key]: value }, preview: null }));
    };
    /** Whether the owner changed a theme or code color away from the one it comes with. */
    const changed = (id: string) => (id.startsWith("theme.") ? themeSetting(id, look).changed : id.startsWith("code.") ? code[id.slice(5) as TokenRole] !== undefined : false);
    /** Gives a theme or code setting back to the theme or the code colors. */
    const reset = (id: string) => (id.startsWith("theme.") ? setThemeSetting(id, undefined) : id.startsWith("code.") ? setCodeColor(id.slice(5) as TokenRole, undefined) : undefined);
    return { get, set, changed, reset, state };
}

// What v11 reads ----------------------------------------------------------------------------------------

/** The code colors, read and set by the picker of color schemes on the page. */
export function useCodeColors(): [Syntax, (id: string) => void] {
    const { get, set } = useSettings();
    return [get("appearance.syntax") as Syntax, (id) => set("appearance.syntax", id)];
}

const codeFonts: Record<string, string> = {
    "sf-mono": '"SF Mono", ui-monospace, Menlo, monospace',
    jetbrains: "var(--nf-jetbrains), ui-monospace, monospace",
    "geist-mono": "var(--nf-geist-mono), ui-monospace, monospace",
    "plex-mono": "var(--nf-plex-mono), ui-monospace, monospace",
};
const uiFonts: Record<string, string> = {
    system: '-apple-system, BlinkMacSystemFont, "SF Pro Text", system-ui, sans-serif',
    inter: "var(--nf-inter), system-ui, sans-serif",
    geist: "var(--nf-geist), system-ui, sans-serif",
};
const leading = (size: string) => `${Math.round(Number(size) * 1.6)}px`;

export type Look = {
    syntax: Syntax;
    /** CSS variables for the root: --code-font, --code-size, --code-leading, --term-size, --term-leading, --chat-size, and the interface font. */
    vars: CSSProperties;
    thinking: boolean;
    toolsOpen: boolean;
    times: boolean;
    sendWithCmd: boolean;
    tabCounts: boolean;
    hint: boolean;
    cursor: "block" | "bar" | "underline";
    blink: boolean;
    motion: "user" | "always" | "never";
};

/** The settings that change how v11 looks and behaves. */
export function useLook(): Look {
    const { get } = useSettings();
    const { code: tokens } = useCustoms();
    const code = String(get("editor.size"));
    const term = String(get("terminal.size"));
    const motion = get("appearance.motion");
    return {
        syntax: customSyntax(get("appearance.syntax") as Syntax, tokens),
        vars: {
            "--code-font": codeFonts[String(get("editor.font"))] ?? codeFonts["sf-mono"],
            "--code-size": `${code}px`,
            "--code-leading": leading(code),
            "--term-size": `${term}px`,
            "--term-leading": leading(term),
            "--chat-size": `${get("appearance.chatSize")}px`,
            // A theme that brings its own interface face (Affect: Inter) wins over the setting.
            fontFamily: `var(--theme-font-ui, ${uiFonts[String(get("appearance.uiFont"))] ?? uiFonts.system})`,
        } as CSSProperties,
        thinking: get("chat.thinking") === true,
        toolsOpen: get("chat.toolsOpen") === true,
        times: get("chat.times") === true,
        sendWithCmd: get("chat.send") === "cmd",
        tabCounts: get("appearance.tabCounts") === true,
        hint: get("editor.hint") === true,
        cursor: get("terminal.cursor") as Look["cursor"],
        blink: get("terminal.blink") === true,
        motion: motion === "less" ? "always" : motion === "full" ? "never" : "user",
    };
}

/** The root of v11, wearing the settings: fonts and sizes as CSS variables, and the motion the owner chose. */
export function LookRoot({ style, children, ...rest }: React.HTMLAttributes<HTMLDivElement>) {
    const look = useLook();
    return (
        <MotionConfig reducedMotion={look.motion}>
            <div {...rest} style={{ ...style, ...look.vars }}>
                {children}
            </div>
        </MotionConfig>
    );
}

// Small parts ---------------------------------------------------------------------------------------------

function Keys({ keys, quiet = false }: { keys: string[]; quiet?: boolean }) {
    return (
        <span className="flex shrink-0 items-center gap-1">
            {keys.map((key, index) => (
                <kbd key={index} className="flex h-[20px] min-w-[20px] items-center justify-center rounded-[5px] px-1.5 font-system text-[11.5px] leading-none" style={{ background: quiet ? "rgba(255,255,255,0.05)" : "rgba(255,255,255,0.08)", color: c.soft }}>
                    {key}
                </kbd>
            ))}
        </span>
    );
}

/** A text with some letters lit: the ones the search matched. */
function Marked({ text, hits }: { text: string; hits?: number[] }) {
    if (!hits?.length) return <>{text}</>;
    const lit = new Set(hits);
    const runs: { text: string; lit: boolean }[] = [];
    [...text].forEach((char, index) => {
        const last = runs.at(-1);
        if (last && last.lit === lit.has(index)) last.text += char;
        else runs.push({ text: char, lit: lit.has(index) });
    });
    return (
        <>
            {runs.map((run, index) =>
                run.lit ? (
                    <span key={index} className="font-semibold" style={{ color: c.match }}>
                        {run.text}
                    </span>
                ) : (
                    <Fragment key={index}>{run.text}</Fragment>
                ),
            )}
        </>
    );
}

function FileMark({ path }: { path: string }) {
    const Icon = path.endsWith(".json") ? Braces : path.endsWith(".md") ? FileText : path.endsWith(".sql") ? Database : FileCode;
    return <Icon size={15} strokeWidth={1.5} className="shrink-0" style={{ color: c.mute }} aria-hidden />;
}

// Search ------------------------------------------------------------------------------------------------

type Match = { score: number; hits: number[] };
const boundary = (text: string, index: number) => index === 0 || /[\s/._:\-]/.test(text[index - 1]);

/** One word of the query: a plain substring, or its letters in runs where each new run starts a word ("scft" finds "score-fight.test"). */
function matchWord(word: string, hay: string): Match | null {
    const at = hay.indexOf(word);
    if (at >= 0) return { score: 100 + (boundary(hay, at) ? 30 : 0) - at * 0.2, hits: [...word].map((_, index) => at + index) };
    const hits: number[] = [];
    let from = 0;
    for (const char of word) {
        const next = hits.length && hay[from] === char ? from : [...hay].findIndex((letter, index) => index >= from && letter === char && boundary(hay, index));
        if (next < 0) return null;
        hits.push(next);
        from = next + 1;
    }
    return { score: 40 + hits.length - hits[0] * 0.2, hits };
}

/** VS Code's kind of match: every word of the query is found, in its letters or at the starts of words. */
function fuzzy(query: string, text: string): Match | null {
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    if (!words.length) return { score: 0, hits: [] };
    const hay = text.toLowerCase();
    let score = -hay.length * 0.01;
    const hits: number[] = [];
    for (const word of words) {
        const found = matchWord(word, hay);
        if (!found) return null;
        score += found.score;
        hits.push(...found.hits);
    }
    return { score, hits };
}

// The palette ---------------------------------------------------------------------------------------------

type Item = {
    key: string;
    label: string;
    hits?: number[];
    detail?: string;
    detailHits?: number[];
    group?: string;
    icon?: ReactNode;
    aside?: ReactNode;
    keys?: string[];
    checked?: boolean;
    /** Opens the row in the Settings window. */
    gear?: () => void;
    run: () => void;
    /** Called when the row becomes the selected one: a live preview. */
    focus?: () => void;
};

type Step = { kind: "root" } | { kind: "pick"; title: string; placeholder: string; items: (query: string) => Item[]; back: string; onLeave?: () => void } | { kind: "input"; setting: Setting; repo: string };

export type DockActions = { reset: () => void; openData: (page: string) => void };

/** Runs a shortcut of v11 as if it were typed, so the palette and the keyboard share one code path. */
const press = (code: string, mods: { alt?: boolean } = {}) => window.dispatchEvent(new KeyboardEvent("keydown", { code, key: code.replace("Key", "").toLowerCase(), metaKey: true, altKey: mods.alt ?? false, bubbles: true }));

type Command = { id: string; title: string; keys?: string[]; when?: boolean; keepOpen?: boolean; run: () => void };

export const shortcutList: { title: string; keys: string[] }[] = [
    { title: "Go to file", keys: ["⌘", "P"] },
    { title: "Show all commands", keys: ["⇧", "⌘", "P"] },
    { title: "Open settings", keys: ["⌘", ","] },
    { title: "Find in files", keys: ["⇧", "⌘", "F"] },
    { title: "Go to line", keys: ["⌃", "G"] },
    { title: "Go to symbol in file", keys: ["⇧", "⌘", "O"] },
    { title: "Go back", keys: ["⌃", "-"] },
    { title: "Show or hide the workspaces", keys: ["⌘", "B"] },
    { title: "Show or hide the tools", keys: ["⌥", "⌘", "B"] },
    { title: "Show or hide the terminal", keys: ["⌘", "J"] },
    { title: "Open a definition", keys: ["⌘", "Click"] },
    { title: "Give a panel the whole window", keys: ["Double-click its tab"] },
    { title: "Close a tab", keys: ["Middle click"] },
];

function symbolsOf(path: string, text: string): { name: string; kind: string; line: number }[] {
    const found: { name: string; kind: string; line: number }[] = [];
    text.split("\n").forEach((line, index) => {
        const code = line.match(/^\s*(?:export\s+)?(?:default\s+)?(?:async\s+)?(?:public\s+|private\s+)?(function|class|interface|type|enum|const|struct|func|protocol|extension|let)\s+([A-Za-z_$][\w$]*)/);
        const heading = path.endsWith(".md") ? line.match(/^#{1,3}\s+(.+)/) : null;
        const table = line.match(/^\s*create\s+(table|function|index|policy)\s+(?:if not exists\s+)?"?([\w.]+)"?/i);
        if (code) found.push({ name: code[2], kind: code[1], line: index + 1 });
        else if (heading) found.push({ name: heading[1], kind: "heading", line: index + 1 });
        else if (table) found.push({ name: table[2], kind: table[1].toLowerCase(), line: index + 1 });
    });
    return found;
}

function CommandPalette({ initial, actions }: { initial: string; actions: DockActions }) {
    const ide = useIde();
    const { get, set, state } = useSettings();
    const reduce = useReducedMotion();
    const [text, setText] = useState(initial);
    const [step, setStep] = useState<Step>({ kind: "root" });
    const [index, setIndex] = useState(0);
    const inputRef = useRef<HTMLInputElement>(null);
    const listRef = useRef<HTMLDivElement>(null);
    const ref = useDismiss<HTMLDivElement>(true, closePalette);
    const repo = ide.workspace.repo;

    useEffect(() => {
        const before = document.activeElement as HTMLElement | null;
        inputRef.current?.focus();
        return () => before?.focus?.();
    }, []);

    const back = (to = ">") => {
        setPreview(null);
        setStep({ kind: "root" });
        setText(to);
    };

    const commit = (setting: Setting, value: Value, scope = repo) => {
        set(setting.id, value, scope);
        remember(`set:${setting.id}`);
        closePalette();
        say(`${sectionOf(setting.section).category}: ${setting.label}, ${labelOf(setting, value)}`);
    };

    /** What a setting does when it is chosen: a switch flips, a choice opens its list, a text asks for the new text. */
    const chooseSetting = (setting: Setting) => {
        if (setting.kind === "toggle") return commit(setting, get(setting.id) !== true);
        if (setting.kind === "text" || setting.kind === "color") {
            setStep({ kind: "input", setting, repo });
            setText(String(get(setting.id)));
            setIndex(0);
            return;
        }
        const now = String(get(setting.id));
        const options = setting.options;
        setStep({
            kind: "pick",
            title: `${sectionOf(setting.section).category}: ${setting.label}`,
            placeholder: setting.preview ? `${setting.label}: the arrow keys show each one` : `Choose the ${setting.label.toLowerCase()}`,
            back: ">",
            onLeave: setting.preview ? () => setPreview(null) : undefined,
            items: (query) =>
                options
                    .map((option: Choice) => ({ option, match: fuzzy(query, option.label) }))
                    .filter((entry): entry is { option: Choice; match: Match } => entry.match !== null)
                    .map(({ option, match }) => ({
                        key: option.value,
                        label: option.label,
                        hits: match.hits,
                        detail: option.note,
                        checked: option.value === now,
                        run: () => commit(setting, option.value),
                        focus: setting.preview ? () => setPreview({ id: setting.id, value: option.value }) : undefined,
                    })),
        });
        setText("");
        setIndex(Math.max(0, options.findIndex((option) => option.value === now)));
    };

    const commands: Command[] = [
        { id: "go.file", title: "Go to file", keys: ["⌘", "P"], keepOpen: true, run: () => setText("") },
        { id: "go.line", title: "Go to line", keys: ["⌃", "G"], keepOpen: true, run: () => setText(":") },
        { id: "go.symbol", title: "Go to symbol in file", keys: ["⇧", "⌘", "O"], keepOpen: true, run: () => setText("@") },
        { id: "prefs.open", title: "Preferences: Open settings", keys: ["⌘", ","], run: () => openSettings() },
        { id: "prefs.keys", title: "Preferences: Keyboard shortcuts", run: () => openSettings("shortcuts") },
        { id: "usage.open", title: "Usage: Show the usage of each account", run: () => openSettings("usage") },
        { id: "view.workspaces", title: "View: Show or hide the workspaces", keys: ["⌘", "B"], run: () => press("KeyB") },
        { id: "view.tools", title: "View: Show or hide the tools", keys: ["⌥", "⌘", "B"], run: () => press("KeyB", { alt: true }) },
        { id: "view.terminal", title: "View: Show or hide the terminal", keys: ["⌘", "J"], run: () => press("KeyJ") },
        { id: "view.reset", title: "View: Reset the layout", run: actions.reset },
        { id: "data.home", title: "Data: Show every connection", run: () => actions.openData("home") },
        { id: "data.database", title: "Data: Open database", run: () => actions.openData("sql-rows") },
        { id: "data.redis", title: "Data: Open Redis", run: () => actions.openData("redis-keys") },
        { id: "data.bucket", title: "Data: Open bucket", run: () => actions.openData("bucket") },
        { id: "chat.new", title: "Chat: New chat", run: ide.newChat },
        { id: "search.files", title: "Search: Find in files", keys: ["⇧", "⌘", "F"], run: ide.openSearch },
        { id: "editor.back", title: "Editor: Go back", keys: ["⌃", "-"], when: ide.canGoBack, run: ide.goBack },
        {
            id: "workspace.switch",
            title: "Workspace: Switch to another workspace",
            keepOpen: true,
            run: () => {
                setStep({
                    kind: "pick",
                    title: "Switch workspace",
                    placeholder: "Find a workspace",
                    back: ">",
                    items: (query) =>
                        workspaces
                            .map((item) => ({ item, match: fuzzy(query, item.title) }))
                            .filter((entry) => entry.match !== null)
                            .sort((a, b) => (query ? (b.match?.score ?? 0) - (a.match?.score ?? 0) : 0))
                            .map(({ item, match }) => ({
                                key: item.id,
                                label: item.title,
                                hits: match?.hits,
                                detail: item.branch,
                                checked: item.id === ide.workspace.id,
                                aside: item.host !== "home" ? hosts[item.host].name : undefined,
                                run: () => {
                                    ide.selectWorkspace(item.id);
                                    closePalette();
                                },
                            })),
                });
                setText("");
                setIndex(0);
            },
        },
        {
            id: "approvals.forget",
            title: "Approvals: Forget an always-allowed command",
            keepOpen: true,
            run: () => {
                setStep({
                    kind: "pick",
                    title: "Forget an always-allowed command",
                    placeholder: "Find a command",
                    back: ">",
                    items: (query) => {
                        const left = allowList.filter((entry) => !current().removed.includes(entry.id));
                        if (!left.length) return [{ key: "none", label: "No command is always allowed", run: closePalette }];
                        return left
                            .map((entry) => ({ entry, match: fuzzy(query, entry.command) }))
                            .filter((found) => found.match !== null)
                            .map(({ entry, match }) => ({
                                key: entry.id,
                                label: entry.command,
                                hits: match?.hits,
                                detail: `${hosts[entry.host].name}, in ${entry.folder}`,
                                run: () => {
                                    update((now) => ({ removed: [...now.removed, entry.id] }));
                                    closePalette();
                                    say(`It asks again before ${entry.command}`);
                                },
                            }));
                    },
                });
                setText("");
                setIndex(0);
            },
        },
        { id: "window.reload", title: "Developer: Reload the window", keys: ["⌘", "R"], run: () => window.location.reload() },
    ];

    const stepItems = (): { items: Item[]; note?: string } => {
        if (step.kind === "pick") return { items: step.items(text) };
        if (step.kind === "input") return { items: [], note: "Press Return to save, or Escape to leave it as it is." };

        // Commands, and every setting as a command.
        if (text.startsWith(">")) {
            const query = text.slice(1).trim();
            const fromCommands: (Item & { id: string; score: number })[] = commands
                .filter((command) => command.when !== false)
                .map((command) => ({ command, match: fuzzy(query, command.title) }))
                .filter((entry) => entry.match !== null)
                .map(({ command, match }) => ({
                    id: command.id,
                    // An action ranks a little above a setting that matches as well.
                    score: (match?.score ?? 0) + 5,
                    key: command.id,
                    label: command.title,
                    hits: match?.hits,
                    keys: command.keys,
                    run: () => {
                        remember(command.id);
                        if (!command.keepOpen) closePalette();
                        command.run();
                    },
                }));
            const fromSettings: (Item & { id: string; score: number })[] = settings
                .map((setting) => {
                    const title = `${sectionOf(setting.section).category}: ${setting.label}`;
                    return { setting, title, match: fuzzy(query, title) ?? (query && fuzzy(query, `${setting.keywords ?? ""} ${setting.description ?? ""}`) ? { score: 1, hits: [] } : null) };
                })
                .filter((entry) => entry.match !== null)
                .map(({ setting, title, match }) => {
                    const value = get(setting.id);
                    return {
                        id: `set:${setting.id}`,
                        score: match?.score ?? 0,
                        key: setting.id,
                        label: title,
                        hits: match?.hits,
                        aside:
                            setting.kind === "toggle" ? (
                                <span className="rounded-[5px] px-1.5 text-[11.5px] leading-[18px]" style={{ background: value === true ? "rgba(79,134,236,0.22)" : "rgba(255,255,255,0.07)", color: value === true ? c.match : c.mute }}>
                                    {value === true ? "On" : "Off"}
                                </span>
                            ) : setting.kind === "color" ? (
                                <span className="flex items-center gap-1.5 font-[family-name:var(--code-font)] text-[11.5px]">
                                    <span className="size-3 rounded-[3px]" style={{ background: String(value), boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.14)" }} />
                                    {labelOf(setting, value)}
                                </span>
                            ) : (
                                <span className={`max-w-[180px] truncate ${setting.kind === "text" && setting.mono ? "font-[family-name:var(--code-font)] text-[11.5px]" : ""}`}>{labelOf(setting, value)}</span>
                            ),
                        gear: () => openSettings(setting.section, setting.id),
                        run: () => chooseSetting(setting),
                    };
                });
            const all = [...fromCommands, ...fromSettings];
            if (query) return { items: all.sort((a, b) => b.score - a.score) };
            const recent = state.recent.map((id) => all.find((item) => item.id === id)).filter((item): item is Item & { id: string; score: number } => Boolean(item));
            const rest = all.filter((item) => !state.recent.includes(item.id)).sort((a, b) => a.label.localeCompare(b.label));
            return { items: [...recent.map((item) => ({ ...item, group: "Recently used" })), ...rest.map((item) => ({ ...item, group: recent.length ? "All commands" : undefined }))] };
        }

        // A line of the open file.
        if (text.startsWith(":")) {
            const path = ide.activeFile;
            if (!path) return { items: [], note: "Open a file first, then type the number of a line." };
            const count = (ide.files[path] ?? "").split("\n").length;
            const line = Number.parseInt(text.slice(1), 10);
            if (!Number.isFinite(line)) return { items: [], note: `Type a line number between 1 and ${count} in ${baseName(path)}.` };
            const target = Math.min(Math.max(line, 1), count);
            return {
                items: [
                    {
                        key: "line",
                        label: `Go to line ${target}`,
                        detail: baseName(path),
                        icon: <Hash size={15} strokeWidth={stroke} style={{ color: c.mute }} />,
                        run: () => {
                            ide.openFile(path, target);
                            closePalette();
                        },
                    },
                ],
            };
        }

        // A symbol of the open file.
        if (text.startsWith("@")) {
            const path = ide.activeFile;
            if (!path) return { items: [], note: "Open a file first, then find a name in it." };
            const query = text.slice(1).trim();
            const found = symbolsOf(path, ide.files[path] ?? "")
                .map((symbol) => ({ symbol, match: fuzzy(query, symbol.name) }))
                .filter((entry) => entry.match !== null)
                .sort((a, b) => (query ? (b.match?.score ?? 0) - (a.match?.score ?? 0) : a.symbol.line - b.symbol.line));
            if (!found.length) return { items: [], note: query ? "No symbol matches." : `${baseName(path)} declares no symbol.` };
            return {
                items: found.map(({ symbol, match }) => ({
                    key: `${symbol.name}:${symbol.line}`,
                    label: symbol.name,
                    hits: match?.hits,
                    detail: symbol.kind,
                    icon: <AtSign size={14} strokeWidth={stroke} style={{ color: c.mute }} />,
                    aside: <span className="tabular-nums">{symbol.line}</span>,
                    run: () => {
                        ide.openFile(path, symbol.line);
                        closePalette();
                    },
                })),
            };
        }

        // The ways to use the palette.
        if (text.startsWith("?")) {
            const modes: [string, string][] = [
                ["", "Go to file"],
                [">", "Show and run commands"],
                [":", "Go to line"],
                ["@", "Go to symbol in file"],
            ];
            return {
                items: modes.map(([prefix, label]) => ({
                    key: prefix || "file",
                    label,
                    icon: (
                        <span className="flex w-[15px] justify-center font-[family-name:var(--code-font)] text-[13px]" style={{ color: c.soft }}>
                            {prefix || "…"}
                        </span>
                    ),
                    run: () => setText(prefix),
                })),
            };
        }

        // Files: the recent ones first, then every file of the workspace.
        const paths = Object.keys(ide.files);
        const query = text.trim();
        if (!query) {
            const recent = [ide.activeFile, ...[...ide.openFiles].reverse()].filter((path, at, all): path is string => Boolean(path) && all.indexOf(path) === at && paths.includes(path as string));
            const rest = paths.filter((path) => !recent.includes(path)).sort((a, b) => a.localeCompare(b));
            const row = (path: string, group: string): Item => ({ key: path, label: baseName(path), detail: dirName(path), group, icon: <FileMark path={path} />, run: () => openAndClose(path) });
            return { items: [...recent.map((path) => row(path, "Recently opened")), ...rest.map((path) => row(path, "Files"))] };
        }
        const found = paths
            .map((path) => {
                const name = baseName(path);
                const offset = path.length - name.length;
                const inName = fuzzy(query, name);
                if (inName) return { path, score: inName.score + 50, nameHits: inName.hits, dirHits: [] as number[] };
                const inPath = fuzzy(query, path);
                if (!inPath) return null;
                return { path, score: inPath.score, nameHits: inPath.hits.filter((hit) => hit >= offset).map((hit) => hit - offset), dirHits: inPath.hits.filter((hit) => hit < offset) };
            })
            .filter((entry): entry is { path: string; score: number; nameHits: number[]; dirHits: number[] } => entry !== null)
            .sort((a, b) => b.score - a.score || a.path.length - b.path.length)
            .slice(0, 60);
        if (!found.length) return { items: [], note: "No file matches. Type > to run a command." };
        return {
            items: found.map(({ path, nameHits, dirHits }) => ({ key: path, label: baseName(path), hits: nameHits, detail: dirName(path), detailHits: dirHits, icon: <FileMark path={path} />, run: () => openAndClose(path) })),
        };
    };

    const openAndClose = (path: string) => {
        ide.openFile(path);
        closePalette();
    };

    const { items, note } = stepItems();
    const selected = Math.min(index, Math.max(items.length - 1, 0));

    // The selected row stays in view, and shows itself live when it can.
    const focusKey = items[selected]?.key;
    useLayoutEffect(() => {
        listRef.current?.querySelector<HTMLElement>(`[data-index="${selected}"]`)?.scrollIntoView({ block: "nearest" });
        items[selected]?.focus?.();
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [focusKey, step]);

    const onKey = (event: React.KeyboardEvent<HTMLInputElement>) => {
        const down = event.key === "ArrowDown" || (event.ctrlKey && event.key === "n");
        const up = event.key === "ArrowUp" || (event.ctrlKey && event.key === "p");
        if (down || up) {
            event.preventDefault();
            if (items.length) setIndex((selected + (down ? 1 : items.length - 1)) % items.length);
        } else if (event.key === "Enter") {
            event.preventDefault();
            if (step.kind === "input") {
                if (step.setting.kind !== "color") return commit(step.setting, text.trim(), step.repo);
                const color = readColor(text);
                return color ? commit(step.setting, color, step.repo) : say(`“${text.trim()}” is not a color. Try #7AA2F7, teal or rgb(120 160 240)`);
            }
            items[selected]?.run();
        } else if (event.key === "Backspace" && text === "" && step.kind !== "root") {
            event.preventDefault();
            step.kind === "pick" && step.onLeave?.();
            back(step.kind === "pick" ? step.back : ">");
        }
    };

    const title = step.kind === "pick" ? step.title : step.kind === "input" ? `${sectionOf(step.setting.section).category}: ${step.setting.label}${step.setting.project ? `, in ${step.repo}` : ""}` : null;
    const placeholder = step.kind === "pick" ? step.placeholder : step.kind === "input" ? (step.setting.kind === "text" ? (step.setting.placeholder ?? "") : step.setting.kind === "color" ? "#7AA2F7, teal or rgb(120 160 240)" : "") : "Find a file by name. > for commands, ? for help";
    const root = typeof document !== "undefined" ? document.getElementById("v11-root") : null;
    if (!root) return null;

    return createPortal(
        <motion.div
            ref={ref}
            role="dialog"
            aria-label="Command palette"
            initial={{ opacity: 0, y: reduce ? 0 : -6, scale: reduce ? 1 : 0.985 }}
            animate={{ opacity: 1, y: 0, scale: 1 }}
            transition={{ duration: reduce ? 0 : 0.14, ease }}
            className="fixed left-1/2 top-[52px] z-[60] w-[640px] max-w-[calc(100vw-48px)] overflow-hidden rounded-[14px]"
            style={{ background: c.menu, boxShadow: shadow, x: "-50%" }}
        >
            {title ? (
                <div className="flex h-8 items-center gap-2 px-4 pt-2 text-[12px]" style={{ color: c.mute }}>
                    {title}
                    <span className="ml-auto flex items-center gap-1.5">
                        <Keys keys={["⌫"]} quiet />
                        back
                    </span>
                </div>
            ) : null}
            <div className="flex h-[46px] items-center gap-3 px-4">
                {(text.startsWith(">") && step.kind === "root") || step.kind === "input" ? null : <Search size={16} strokeWidth={stroke} className="shrink-0" style={{ color: c.mute }} />}
                <input
                    ref={inputRef}
                    value={text}
                    onChange={(event) => {
                        setText(event.target.value);
                        setIndex(0);
                    }}
                    onKeyDown={onKey}
                    placeholder={placeholder}
                    aria-label={title ?? "Find a file, or type > for commands"}
                    aria-controls="v11-palette-list"
                    aria-activedescendant={items[selected] ? `v11-palette-${selected}` : undefined}
                    role="combobox"
                    aria-expanded
                    spellCheck={false}
                    className={`min-w-0 flex-1 bg-transparent text-[14.5px] outline-none placeholder:text-[var(--mute)] ${step.kind === "input" && step.setting.kind === "text" && step.setting.mono ? "font-[family-name:var(--code-font)] text-[13.5px]" : ""}`}
                    style={{ color: c.text }}
                />
            </div>
            <div className="h-px" style={{ background: c.line }} />
            <div ref={listRef} id="v11-palette-list" role="listbox" className="max-h-[min(440px,calc(100dvh-200px))] overflow-y-auto p-1.5">
                {note ? (
                    <p className="flex min-h-9 items-center gap-2.5 px-2.5 text-[13px]" style={{ color: c.mute }}>
                        {step.kind === "input" ? <CornerDownLeft size={14} strokeWidth={stroke} /> : null}
                        {note}
                    </p>
                ) : null}
                {items.map((item, at) => {
                    const on = at === selected;
                    const header = item.group && item.group !== items[at - 1]?.group;
                    return (
                        <Fragment key={item.key}>
                            {header ? (
                                <div className={`px-2.5 pb-1 text-[12px] ${at === 0 ? "pt-1.5" : "pt-3"}`} style={{ color: c.mute }}>
                                    {item.group}
                                </div>
                            ) : null}
                            <div
                                id={`v11-palette-${at}`}
                                data-index={at}
                                role="option"
                                aria-selected={on}
                                onMouseMove={() => at !== selected && setIndex(at)}
                                onClick={item.run}
                                className="group flex h-[34px] cursor-default items-center gap-2.5 rounded-[9px] px-2.5 text-[13.5px]"
                                style={{ background: on ? c.press : undefined }}
                            >
                                {item.icon}
                                <span className="shrink-0 truncate" style={{ color: c.text, maxWidth: item.detail ? "62%" : undefined }}>
                                    <Marked text={item.label} hits={item.hits} />
                                </span>
                                {item.detail ? (
                                    <span className="min-w-0 truncate text-[12.5px]" style={{ color: c.mute }}>
                                        <Marked text={item.detail} hits={item.detailHits} />
                                    </span>
                                ) : null}
                                <span className="ml-auto flex shrink-0 items-center gap-2 pl-3 text-[12.5px]" style={{ color: c.mute }}>
                                    {item.aside}
                                    {item.keys ? <Keys keys={item.keys} /> : null}
                                    {item.checked ? <Check size={15} strokeWidth={stroke} style={{ color: c.text }} /> : null}
                                    {item.gear ? (
                                        <button
                                            type="button"
                                            aria-label={`Open ${item.label} in Settings`}
                                            title="Open in Settings"
                                            onClick={(event) => {
                                                event.stopPropagation();
                                                item.gear?.();
                                            }}
                                            className={`-mr-1 flex size-6 items-center justify-center rounded-md transition-colors duration-100 hover:bg-white/[0.08] hover:text-[var(--text)] ${on ? "opacity-100" : "opacity-0 group-hover:opacity-100"}`}
                                        >
                                            <Settings2 size={14} strokeWidth={stroke} />
                                        </button>
                                    ) : null}
                                </span>
                            </div>
                        </Fragment>
                    );
                })}
            </div>
            {step.kind === "root" && text === "" ? (
                <div className="flex h-9 items-center gap-4 px-4 text-[12px]" style={{ color: c.mute, boxShadow: `inset 0 1px 0 ${c.line}` }}>
                    <span className="flex items-center gap-1.5">
                        <Keys keys={[">"]} quiet /> commands and settings
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Keys keys={[":"]} quiet /> line
                    </span>
                    <span className="flex items-center gap-1.5">
                        <Keys keys={["@"]} quiet /> symbol
                    </span>
                    <span className="ml-auto flex items-center gap-1.5">
                        <CircleHelp size={13} strokeWidth={stroke} /> type ? for help
                    </span>
                </div>
            ) : null}
        </motion.div>,
        root,
    );
}

// The Settings window ------------------------------------------------------------------------------------

export function Switch({ on, label, onChange, disabled = false, small = false }: { on: boolean; label: string; onChange: (on: boolean) => void; disabled?: boolean; small?: boolean }) {
    return (
        <button
            type="button"
            role="switch"
            aria-checked={on}
            aria-label={label}
            disabled={disabled}
            onClick={() => onChange(!on)}
            className={`relative shrink-0 rounded-full transition-colors duration-150 disabled:opacity-50 ${small ? "h-4 w-[28px]" : "h-[20px] w-[34px]"}`}
            style={{ background: on ? c.blue : "rgba(255,255,255,0.16)" }}
        >
            <span className={`absolute left-[2px] top-[2px] rounded-full bg-white shadow-[0_1px_2px_rgba(0,0,0,0.35)] transition-transform duration-150 motion-reduce:transition-none ${small ? "size-3" : "size-4"}`} style={{ transform: on ? `translateX(${small ? 12 : 14}px)` : "none" }} />
        </button>
    );
}

function Segmented({ options, value, label, onChange }: { options: Choice[]; value: string; label: string; onChange: (value: string) => void }) {
    return (
        <span role="radiogroup" aria-label={label} className="flex shrink-0 rounded-[9px] p-[3px]" style={{ background: c.field, boxShadow: `inset 0 0 0 1px ${c.line}` }}>
            {options.map((option) => {
                const on = option.value === value;
                return (
                    <button
                        key={option.value}
                        type="button"
                        role="radio"
                        aria-checked={on}
                        onClick={() => onChange(option.value)}
                        className="h-[26px] rounded-[7px] px-3 text-[12.5px] transition-colors duration-150"
                        style={{ background: on ? "rgba(255,255,255,0.11)" : undefined, color: on ? c.text : c.soft, boxShadow: on ? "0 1px 2px rgba(0,0,0,0.25)" : undefined }}
                    >
                        {option.label}
                    </button>
                );
            })}
        </span>
    );
}

/** A choice from a list, drawn over the window so that the scroll of the pane does not cut it. `compact`: the small one of the Settings tab, which fills its row. */
export function Select({ options, value, label, onChange, fonts, compact = false }: { options: Choice[]; value: string; label: string; onChange: (value: string) => void; fonts?: Record<string, string>; compact?: boolean }) {
    const [open, setOpen] = useState<DOMRect | null>(null);
    const ref = useDismiss<HTMLDivElement>(open !== null, () => setOpen(null));
    const listRef = useRef<HTMLDivElement>(null);
    const chosen = options.find((option) => option.value === value);
    useEffect(() => {
        if (open) listRef.current?.querySelector<HTMLElement>('[aria-checked="true"]')?.focus();
    }, [open]);
    const buttonRef = useRef<HTMLButtonElement>(null);
    const move = (event: React.KeyboardEvent) => {
        // Escape closes the list, not the Settings window: stopping it here keeps the dialog from hearing it.
        if (event.key === "Escape") {
            event.preventDefault();
            setOpen(null);
            buttonRef.current?.focus();
            return;
        }
        if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
        event.preventDefault();
        const buttons = [...(listRef.current?.querySelectorAll<HTMLElement>("button") ?? [])];
        const at = buttons.indexOf(document.activeElement as HTMLElement);
        buttons[(at + (event.key === "ArrowDown" ? 1 : buttons.length - 1)) % buttons.length]?.focus();
    };
    const top = open ? Math.min(open.bottom + 6, window.innerHeight - Math.min(options.length * 32 + 12, 320) - 12) : 0;
    return (
        <div ref={ref} className={compact ? "min-w-0 flex-1" : "shrink-0"}>
            <button
                ref={buttonRef}
                type="button"
                aria-haspopup="listbox"
                aria-expanded={open !== null}
                aria-label={`${label}: ${chosen?.label ?? value}`}
                onClick={(event) => setOpen(open ? null : event.currentTarget.getBoundingClientRect())}
                className={`flex items-center gap-2 transition-colors duration-150 hover:bg-white/[0.09] aria-expanded:bg-white/[0.09] ${compact ? "h-[26px] w-full rounded-[6px] pl-2 pr-1.5 text-[12.5px]" : "h-8 min-w-[132px] rounded-[8px] pl-3 pr-2 text-[13px]"}`}
                style={{ background: "rgba(255,255,255,0.06)", color: c.text, fontFamily: fonts?.[value] }}
            >
                <span className="flex-1 truncate text-left">{chosen?.label ?? value}</span>
                <ChevronsUpDown size={14} strokeWidth={stroke} style={{ color: c.mute }} />
            </button>
            {open ? (
                <div
                    ref={listRef}
                    role="listbox"
                    aria-label={label}
                    onKeyDown={move}
                    className="fixed z-10 max-h-[320px] overflow-y-auto rounded-[12px] p-1.5"
                    style={{ top, right: window.innerWidth - open.right, minWidth: Math.max(open.width, 220), background: c.menu, boxShadow: shadow }}
                >
                    {options.map((option) => (
                        <button
                            key={option.value}
                            type="button"
                            role="option"
                            aria-checked={option.value === value}
                            aria-selected={option.value === value}
                            onClick={() => {
                                onChange(option.value);
                                setOpen(null);
                            }}
                            className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] outline-none transition-colors duration-100 hover:bg-white/[0.06] focus-visible:bg-white/[0.08]"
                            style={{ color: c.text }}
                        >
                            <span className="w-4 shrink-0">{option.value === value ? <Check size={14} strokeWidth={stroke} /> : null}</span>
                            <span style={{ fontFamily: fonts?.[option.value] }}>{option.label}</span>
                            {option.note ? (
                                <span className="ml-auto pl-4 text-[12px]" style={{ color: c.mute }}>
                                    {option.note}
                                </span>
                            ) : null}
                        </button>
                    ))}
                </div>
            ) : null}
        </div>
    );
}

/** A text that saves when it loses focus or on Return. */
/** `compact`: the small field of the Settings tab, which fills its row. */
export function TextField({ value, label, mono, placeholder, compact = false, onChange }: { value: string; label: string; mono?: boolean; placeholder?: string; compact?: boolean; onChange: (value: string) => void }) {
    const [draft, setDraft] = useState(value);
    useEffect(() => setDraft(value), [value]);
    const save = () => {
        if (draft.trim() !== value) onChange(draft.trim());
    };
    return (
        <input
            value={draft}
            aria-label={label}
            placeholder={placeholder}
            spellCheck={false}
            onChange={(event) => setDraft(event.target.value)}
            onBlur={save}
            onKeyDown={(event) => {
                if (event.key === "Enter") event.currentTarget.blur();
            }}
            className={`${compact ? "h-[26px] min-w-0 flex-1 rounded-[6px] px-2" : "h-8 w-[264px] shrink-0 rounded-[8px] px-3"} outline-none transition-shadow duration-150 placeholder:text-[var(--mute)] focus:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)] ${mono ? `font-[family-name:var(--code-font)] ${compact ? "text-[12px]" : "text-[12.5px]"}` : "text-[13px]"}`}
            style={{ background: c.field, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }}
        />
    );
}

export function Button({ children, onClick }: { children: ReactNode; onClick?: () => void }) {
    return (
        <button type="button" onClick={onClick} className="h-[30px] shrink-0 rounded-[8px] px-3 text-[13px] transition-colors duration-150 hover:bg-white/[0.12]" style={{ background: "rgba(255,255,255,0.08)", color: c.text }}>
            {children}
        </button>
    );
}

function Bar({ value }: { value: number }) {
    return (
        <span className="relative h-[5px] w-full overflow-hidden rounded-full" style={{ background: "rgba(255,255,255,0.08)" }}>
            <span className="absolute inset-y-0 left-0 rounded-full" style={{ width: `${Math.max(value, value > 0 ? 1.5 : 0)}%`, background: c.blue }} />
        </span>
    );
}

/** A step slider over the choices of a setting, with the value beside it. */
function Slider({ options, value, label, onChange }: { options: Choice[]; value: string; label: string; onChange: (value: string) => void }) {
    // A value between two steps (saved before the steps changed) sits on the nearest one.
    const at = Math.max(0, options.findIndex((option) => Number(option.value) >= Number(value)));
    const index = options[at]?.value === value ? at : options.reduce((best, option, i) => (Math.abs(Number(option.value) - Number(value)) < Math.abs(Number(options[best].value) - Number(value)) ? i : best), 0);
    return (
        <span className="flex shrink-0 items-center gap-3">
            <input
                type="range"
                min={0}
                max={options.length - 1}
                step={1}
                value={index}
                aria-label={label}
                aria-valuetext={options[index]?.label}
                onChange={(event) => onChange(options[Number(event.target.value)].value)}
                className="v11-range w-[176px]"
                style={{ "--fill": `${(index / Math.max(1, options.length - 1)) * 100}%` } as CSSProperties}
            />
            <span className="w-[42px] text-right text-[12.5px] tabular-nums" style={{ color: c.soft }}>
                {options[index]?.label}
            </span>
        </span>
    );
}

/**
 * A color: a well that opens the system picker, and its hex code to type into (any CSS color reads).
 * `settle` waits that long after the last move of the picker before it saves, for colors that cost work to apply.
 */
function ColorField({ value, label, onChange, settle = 0 }: { value: string; label: string; onChange: (value: string) => void; settle?: number }) {
    const [shown, setShown] = useState(value);
    const [draft, setDraft] = useState(value.toUpperCase());
    const timer = useRef<number | undefined>(undefined);
    useEffect(() => {
        setShown(value);
        setDraft(value.toUpperCase());
    }, [value]);
    useEffect(() => () => window.clearTimeout(timer.current), []);
    const pick = (color: string) => {
        setShown(color);
        setDraft(color.toUpperCase());
        window.clearTimeout(timer.current);
        if (settle) timer.current = window.setTimeout(() => onChange(color), settle);
        else onChange(color);
    };
    const save = () => {
        const color = readColor(draft);
        if (color && color !== value.toLowerCase()) pick(color);
        else setDraft(shown.toUpperCase());
    };
    return (
        <label className="flex h-8 w-[136px] shrink-0 items-center gap-2 rounded-[8px] pl-[5px] pr-2 transition-shadow duration-150 focus-within:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.22)]" style={{ background: c.field, boxShadow: `inset 0 0 0 1px ${c.line}` }}>
            <span className="relative size-[22px] shrink-0 overflow-hidden rounded-[5px]" style={{ background: shown, boxShadow: "inset 0 0 0 1px rgba(255,255,255,0.16)" }}>
                <input type="color" value={toHex6(shown)} onChange={(event) => pick(event.target.value)} aria-label={`${label}: open the color picker`} className="absolute inset-0 size-full cursor-pointer opacity-0" />
            </span>
            <input
                value={draft}
                spellCheck={false}
                aria-label={`${label}, as a color code`}
                onChange={(event) => setDraft(event.target.value)}
                onBlur={save}
                onKeyDown={(event) => {
                    if (event.key === "Enter") event.currentTarget.blur();
                }}
                className="min-w-0 flex-1 bg-transparent font-[family-name:var(--code-font)] text-[12px] tracking-[0.02em] outline-none"
                style={{ color: c.text }}
            />
        </label>
    );
}

/** A theme as a small window: its colors, how its panels meet, and the tab in front. */
function ThemeSwatch({ id }: { id: string }) {
    const { themes: changes } = useCustoms();
    const theme = themes.find((item) => item.id === id) ?? themes[0];
    const look = lookOf(theme, changes[id]);
    const { window: windowColor, raised, text, soft, accent } = look.colors;
    const lines = look.split === "line";
    const line = look.line ?? `color-mix(in srgb, ${text} 12%, transparent)`;
    const radius = lines ? 0 : Math.min(look.radius * 0.4, 7);
    // The frame on the left steps back; the work on the right is lit, under a tab bar in the frame's color.
    const { frame, work } = surfacesOf(look);
    const tab = look.shape === "underline" ? { boxShadow: `inset 0 -2px ${accent}` } : look.shape === "notion" ? { boxShadow: `inset 0 -2px ${text}` } : look.shape === "cursor" || look.shape === "framed" ? { boxShadow: `inset 0 2px ${accent}`, background: look.shape === "cursor" ? work : raised } : { background: raised, borderRadius: look.shape === "capsule" ? 999 : 3 };
    const bar = (width: string, color: string) => <span className="block h-[3px] rounded-full" style={{ width, background: color }} />;
    return (
        <span className="flex h-[60px] overflow-hidden rounded-[7px]" style={{ background: windowColor, padding: lines ? 0 : "0 4px 4px", gap: lines ? 0 : 4, borderTop: lines ? `1px solid ${line}` : undefined }}>
            <span className="flex w-[34%] flex-col gap-[5px] px-[7px] pt-[9px]" style={{ background: frame, borderRadius: radius, marginTop: lines ? 0 : 4, boxShadow: lines ? `1px 0 0 ${line}` : `inset 0 0 0 1px ${line}` }}>
                {bar("80%", text)}
                {bar("62%", soft)}
                {bar("70%", soft)}
            </span>
            <span className="flex flex-1 flex-col overflow-hidden" style={{ background: work, borderRadius: radius, marginTop: lines ? 0 : 4, marginLeft: lines ? 1 : 0, boxShadow: lines ? undefined : `inset 0 0 0 1px ${line}` }}>
                <span className="flex h-[16px] shrink-0 items-stretch gap-[3px] px-[3px] pb-px pt-[3px]" style={{ background: frame, boxShadow: look.tabLine ? `inset 0 -1px ${line}` : undefined }}>
                    <span className="flex w-[38%] items-center px-[5px]" style={tab}>
                        {bar("100%", text)}
                    </span>
                    <span className="flex w-[30%] items-center px-[5px]">{bar("100%", `color-mix(in srgb, ${soft} 55%, transparent)`)}</span>
                </span>
                <span className="flex flex-col gap-[5px] px-[8px] pt-[8px]">
                    {bar("54%", accent)}
                    {bar("78%", soft)}
                </span>
            </span>
        </span>
    );
}

function ThemeGrid({ value, onChange }: { value: string; onChange: (value: string) => void }) {
    const { themes: changes } = useCustoms();
    return (
        <div role="radiogroup" aria-label="Theme" className="grid grid-cols-4 gap-x-3 gap-y-3.5">
            {themes.map((theme) => {
                const on = theme.id === value;
                return (
                    <button key={theme.id} type="button" role="radio" aria-checked={on} title={theme.note} onClick={() => onChange(theme.id)} className="group min-w-0 text-left">
                        <span className="block rounded-[10px] p-[3px] transition-shadow duration-150" style={{ boxShadow: on ? `0 0 0 2px ${c.blue}` : `0 0 0 1px ${c.line}` }}>
                            <ThemeSwatch id={theme.id} />
                        </span>
                        <span className="mt-1.5 flex items-center gap-1.5 px-0.5 text-[12.5px] transition-colors duration-150 group-hover:text-[var(--text)]" style={{ color: on ? c.text : c.soft }}>
                            <span className="truncate">{theme.name}</span>
                            {changes[theme.id] ? <span className="text-[11.5px]" style={{ color: c.mute }}>Changed</span> : null}
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

/** The miniature of a theme, as the Claude app draws it. */
function ThemeCard({ kind }: { kind: string }) {
    const tones = (dark: boolean) => (dark ? { bg: "#1E1E1D", side: "#161615", line: "rgba(255,255,255,0.16)", strong: "rgba(255,255,255,0.5)" } : { bg: "#FBFAF8", side: "#EFEDE9", line: "rgba(0,0,0,0.12)", strong: "rgba(0,0,0,0.42)" });
    const half = (dark: boolean, clip?: string) => {
        const t = tones(dark);
        return (
            <span className="absolute inset-0 flex" style={{ background: t.bg, clipPath: clip }}>
                <span className="flex w-[30%] flex-col gap-[5px] px-[7px] pt-[10px]" style={{ background: t.side }}>
                    <span className="h-[3px] w-[80%] rounded-full" style={{ background: t.strong }} />
                    <span className="h-[3px] w-[60%] rounded-full" style={{ background: t.line }} />
                    <span className="h-[3px] w-[70%] rounded-full" style={{ background: t.line }} />
                </span>
                <span className="flex flex-1 flex-col gap-[5px] px-[9px] pt-[10px]">
                    <span className="h-[3px] w-[55%] rounded-full" style={{ background: t.strong }} />
                    <span className="h-[3px] w-[85%] rounded-full" style={{ background: t.line }} />
                    <span className="h-[3px] w-[70%] rounded-full" style={{ background: t.line }} />
                    <span className="mt-auto mb-[7px] h-[12px] w-full rounded-[4px]" style={{ background: t.line }} />
                </span>
            </span>
        );
    };
    return (
        <span className="relative block h-[72px] w-full overflow-hidden rounded-[8px]">
            {kind === "dark" ? half(true) : kind === "light" ? half(false) : (
                <>
                    {half(false)}
                    {half(true, "polygon(55% 0, 100% 0, 100% 100%, 45% 100%)")}
                </>
            )}
        </span>
    );
}

function ThemeCards({ options, value, onChange }: { options: Choice[]; value: string; onChange: (value: string) => void }) {
    return (
        <div role="radiogroup" aria-label="Theme" className="grid grid-cols-3 gap-3">
            {options.map((option) => {
                const on = option.value === value;
                return (
                    <button key={option.value} type="button" role="radio" aria-checked={on} onClick={() => onChange(option.value)} className="group text-left">
                        <span className="block rounded-[11px] p-[3px] transition-shadow duration-150" style={{ boxShadow: on ? `0 0 0 2px ${c.blue}` : `0 0 0 1px ${c.line}` }}>
                            <ThemeCard kind={option.value} />
                        </span>
                        <span className="mt-2 block text-center text-[12.5px] transition-colors duration-150 group-hover:text-[var(--text)]" style={{ color: on ? c.text : c.soft }}>
                            {option.label}
                        </span>
                    </button>
                );
            })}
        </div>
    );
}

/** One setting as a row: its name and what it does on the left, its control on the right. */
function SettingRow({ setting, repo, flash }: { setting: Setting; repo: string; flash: boolean }) {
    const { get, set, changed, reset } = useSettings();
    const value = get(setting.id, repo);
    const change = (next: Value) => set(setting.id, next, repo);
    const code = setting.id.startsWith("code.");
    let control: ReactNode = null;
    if (setting.kind === "toggle") control = <Switch on={value === true} label={setting.label} onChange={change} />;
    else if (setting.kind === "text") control = <TextField value={String(value)} label={setting.label} mono={setting.mono} placeholder={setting.placeholder} onChange={change} />;
    // A code color makes a new set of colors for every file in view: it saves once the picker rests.
    else if (setting.kind === "color") control = <ColorField value={String(value)} label={setting.label} onChange={change} settle={code ? 180 : 0} />;
    else if (setting.look === "segmented") control = <Segmented options={setting.options} value={String(value)} label={setting.label} onChange={change} />;
    else if (setting.look === "slider") control = <Slider options={setting.options} value={String(value)} label={setting.label} onChange={change} />;
    else if (setting.look !== "cards" && setting.look !== "themes") control = <Select options={setting.options} value={String(value)} label={setting.label} onChange={change} fonts={setting.id === "appearance.uiFont" ? uiFonts : setting.id === "editor.font" ? codeFonts : undefined} />;
    return (
        <div id={`v11-setting-${setting.id}`} className={`-mx-3 rounded-[10px] px-3 py-3 transition-colors duration-700 ${flash ? "bg-white/[0.06]" : ""}`}>
            {setting.kind === "choice" && setting.look === "cards" ? (
                <>
                    <p className="mb-3 text-[13.5px]" style={{ color: c.text }}>
                        {setting.label}
                    </p>
                    <div className="max-w-[440px]">
                        <ThemeCards options={setting.options} value={String(value)} onChange={change} />
                    </div>
                </>
            ) : setting.kind === "choice" && setting.look === "themes" ? (
                <ThemeGrid value={String(value)} onChange={change} />
            ) : (
                <div className="flex items-center gap-6">
                    <div className="min-w-0 flex-1">
                        <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                            {setting.label}
                        </p>
                        {setting.description ? (
                            // A code color shows its own example in its color, as the editor will.
                            <p className={`mt-0.5 max-w-[460px] leading-[1.5] ${code ? "font-[family-name:var(--code-font)] text-[12px]" : "text-[12.5px]"}`} style={{ color: code ? String(value) : c.mute }}>
                                {setting.description}
                            </p>
                        ) : null}
                    </div>
                    {/* The way back to the theme's own value, in a slot kept even when empty so the controls stay in line. */}
                    {setting.id.startsWith("theme.") || code ? (
                        <span className="-mr-3 flex w-7 shrink-0 justify-center">
                            {changed(setting.id) ? (
                                <button type="button" onClick={() => reset(setting.id)} aria-label={`Reset ${setting.label}`} title={code ? "Back to the code colors" : "Back to the theme's own"} className="flex size-7 items-center justify-center rounded-[7px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]" style={{ color: c.mute }}>
                                    <RotateCcw size={13} strokeWidth={stroke} />
                                </button>
                            ) : null}
                        </span>
                    ) : null}
                    {control}
                </div>
            )}
        </div>
    );
}

function Heading({ children, aside, first = false }: { children: ReactNode; aside?: ReactNode; first?: boolean }) {
    return (
        <div className={`flex items-baseline gap-3 pb-1 ${first ? "" : "mt-7"}`}>
            <h3 className="text-[14px] font-medium" style={{ color: c.text }}>
                {children}
            </h3>
            {aside ? (
                <span className="ml-auto text-[12.5px]" style={{ color: c.mute }}>
                    {aside}
                </span>
            ) : null}
        </div>
    );
}

/** The generic rows of a section, under their group headings. */
/** `top`: these rows open their section, so their first heading needs no space above it. */
function Rows({ section, repo, flash, only, headings = true, top = false, asides }: { section: SectionId; repo: string; flash?: string; only?: (setting: Setting) => boolean; headings?: boolean; top?: boolean; asides?: Record<string, ReactNode> }) {
    const { get } = useSettings();
    const list = settings.filter((setting) => setting.section === section && (only ? only(setting) : true) && (!setting.showIf || String(get(setting.showIf.id, repo)) === setting.showIf.is));
    const groups: { name?: string; rows: Setting[] }[] = [];
    for (const setting of list) {
        const last = groups.at(-1);
        if (last && last.name === setting.group) last.rows.push(setting);
        else groups.push({ name: setting.group, rows: [setting] });
    }
    return (
        <>
            {groups.map((group, index) => (
                <section key={`${group.name ?? "rows"}-${index}`}>
                    {group.name && headings ? (
                        <Heading first={top && index === 0} aside={asides?.[group.name]}>
                            {group.name}
                        </Heading>
                    ) : null}
                    {group.rows.map((setting) => (
                        <SettingRow key={setting.id} setting={setting} repo={repo} flash={flash === setting.id} />
                    ))}
                </section>
            ))}
        </>
    );
}

function Divider() {
    return <div className="my-1 h-px" style={{ background: c.line }} />;
}

function UsageRow({ label, detail, value }: { label: string; detail: string; value: number }) {
    return (
        <div className="flex items-center gap-6 py-2.5">
            <div className="w-[200px] shrink-0">
                <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                    {label}
                </p>
                <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                    {detail}
                </p>
            </div>
            <Bar value={value} />
            <span className="w-[76px] shrink-0 text-right text-[12.5px] tabular-nums" style={{ color: c.soft }}>
                {value}% used
            </span>
        </div>
    );
}

function AccountSection({ flash }: { flash?: string }) {
    const { get } = useSettings();
    const name = String(get("account.name")) || "You";
    return (
        <>
            <div className="flex items-center gap-3.5 pb-4">
                <span className="flex size-11 items-center justify-center rounded-full text-[17px] font-medium" style={{ background: "linear-gradient(140deg, #3B4A63, #2B3446)", color: "#DCE6FA" }}>
                    {name.slice(0, 1).toUpperCase()}
                </span>
                <div>
                    <p className="text-[15px] font-medium" style={{ color: c.text }}>
                        {name}
                    </p>
                    <p className="text-[12.5px]" style={{ color: c.mute }}>
                        Bastion 0.5.0 on {hosts.this.name}
                    </p>
                </div>
            </div>
            <Rows section="account" repo="" flash={flash} only={(setting) => !setting.group} />
            <Heading aside={`${claudeAccounts.length} signed in`}>Claude accounts</Heading>
            {claudeAccounts.map((account) => (
                <div key={account.id} className="flex items-center gap-3 py-2.5">
                    <span className="flex size-8 items-center justify-center rounded-[9px] text-[13px] font-medium" style={{ background: c.press, color: c.text }}>
                        {account.id.toUpperCase()}
                    </span>
                    <div className="min-w-0 flex-1">
                        <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                            {account.name}
                        </p>
                        <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                            {account.org}, {account.plan}
                        </p>
                    </div>
                    <span className="text-[12.5px] tabular-nums" style={{ color: c.soft }}>
                        {account.fiveHour}% of the 5-hour window
                    </span>
                </div>
            ))}
            <Rows section="account" repo="" flash={flash} only={(setting) => Boolean(setting.group)} headings={false} />
            <Heading>GitHub</Heading>
            <div className="flex items-center gap-3 py-2.5">
                <span className="flex size-8 items-center justify-center rounded-[9px] font-[family-name:var(--code-font)] text-[12px]" style={{ background: c.press, color: c.text }}>
                    gh
                </span>
                <div className="min-w-0 flex-1">
                    <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                        slooowshutter
                    </p>
                    <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                        Pull requests, reviews and checks come from here.
                    </p>
                </div>
                <span className="flex items-center gap-2 text-[12.5px]" style={{ color: c.soft }}>
                    <span className="size-[7px] rounded-full" style={{ background: c.green }} />
                    Connected
                </span>
            </div>
        </>
    );
}

function UsageSection({ flash }: { flash?: string }) {
    return (
        <>
            <p className="pb-4 text-[14.5px] leading-[1.5]" style={{ color: c.text }}>
                On track. Account b should reach Friday’s reset with room to spare.
            </p>
            <Divider />
            {claudeAccounts.map((account, index) => (
                <section key={account.id}>
                    <Heading first={index === 0} aside={account.plan}>
                        {account.name}
                        <span className="ml-2 font-normal" style={{ color: c.mute }}>
                            {account.org}
                        </span>
                    </Heading>
                    <UsageRow label="5-hour window" detail={account.fiveHourReset} value={account.fiveHour} />
                    <UsageRow label="This week" detail={account.weekReset} value={account.week} />
                    <UsageRow label="Fable this week" detail="Counts toward the week too" value={account.fable} />
                </section>
            ))}
            <Rows section="usage" repo="" flash={flash} />
            <Heading>This week by workspace</Heading>
            {usageByWorkspace.map((item) => (
                <div key={item.title} className="flex items-center gap-6 py-2">
                    <span className="w-[200px] shrink-0 truncate text-[13.5px]" style={{ color: c.text }}>
                        {item.title}
                    </span>
                    <Bar value={item.share} />
                    <span className="w-[76px] shrink-0 text-right text-[12.5px] tabular-nums" style={{ color: c.soft }}>
                        {item.share}%
                    </span>
                </div>
            ))}
        </>
    );
}

function ApprovalsSection({ flash }: { flash?: string }) {
    const { state } = useSettings();
    const left = allowList.filter((entry) => !state.removed.includes(entry.id));
    return (
        <>
            <Rows section="approvals" repo="" flash={flash} only={(setting) => setting.group !== "Privacy"} top />
            <Heading aside={left.length ? `${left.length} commands` : undefined}>Always allowed on {hosts.home.name}</Heading>
            {left.length ? (
                left.map((entry) => (
                    <div key={entry.id} className="flex items-center gap-4 py-2">
                        <div className="min-w-0 flex-1">
                            <code className="block truncate font-[family-name:var(--code-font)] text-[12.5px] leading-5" style={{ color: c.text }}>
                                {entry.command}
                            </code>
                            <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                                In {entry.folder}, since {entry.added}
                            </p>
                        </div>
                        <Button
                            onClick={() => {
                                update((now) => ({ removed: [...now.removed, entry.id] }));
                                say(`It asks again before ${entry.command}`);
                            }}
                        >
                            Remove
                        </Button>
                    </div>
                ))
            ) : (
                <p className="py-2 text-[13px]" style={{ color: c.mute }}>
                    No command is always allowed. Every command asks first.
                </p>
            )}
            <Heading>Settings that come with a project</Heading>
            <div className="flex items-center gap-6 py-3">
                <div className="min-w-0 flex-1">
                    <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                        Ask before they run
                    </p>
                    <p className="mt-0.5 max-w-[460px] text-[12.5px] leading-[1.5]" style={{ color: c.mute }}>
                        Hooks, MCP servers and allowed tools in a repository wait for your OK once in each workspace, and again when they change.
                    </p>
                </div>
                <span className="flex shrink-0 items-center gap-1.5 text-[12.5px]" style={{ color: c.soft }}>
                    <Lock size={13} strokeWidth={stroke} />
                    Always on
                </span>
            </div>
            <Rows section="approvals" repo="" flash={flash} only={(setting) => setting.group === "Privacy"} />
        </>
    );
}

function ProjectsSection({ flash }: { flash?: string }) {
    const { workspace } = useIde();
    const [repo, setRepo] = useState(workspace.repo);
    return (
        <>
            <Rows section="projects" repo={repo} flash={flash} only={(setting) => !setting.project} />
            <Divider />
            <div className="flex items-center gap-6 py-3">
                <div className="min-w-0 flex-1">
                    <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                        Project
                    </p>
                    <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: c.mute }}>
                        Saved in <code className="font-[family-name:var(--code-font)] text-[12px]">bastion.json</code> in its main folder, so the settings travel with the repository.
                    </p>
                </div>
                <Select options={repos.map((name) => ({ value: name, label: name, note: name === workspace.repo ? "This workspace" : undefined }))} value={repo} label="Project" onChange={setRepo} />
            </div>
            <Rows section="projects" repo={repo} flash={flash} only={(setting) => Boolean(setting.project)} />
        </>
    );
}

function AgentsSection({ flash }: { flash?: string }) {
    const { get, set } = useSettings();
    return (
        <>
            <Heading first>Installed</Heading>
            {installedAgents.map((agent) => (
                <div key={agent.name} id={agent.pathSetting ? `v11-setting-${agent.pathSetting}` : undefined} className={`-mx-3 flex items-center gap-6 rounded-[10px] px-3 py-3 transition-colors duration-700 ${flash === agent.pathSetting ? "bg-white/[0.06]" : ""}`}>
                    <div className="min-w-0 flex-1">
                        <p className="text-[13.5px] leading-5" style={{ color: agent.version ? c.text : c.mute }}>
                            {agent.name}
                            {agent.version ? (
                                <span className="ml-2 text-[12.5px] tabular-nums" style={{ color: c.mute }}>
                                    {agent.version}
                                </span>
                            ) : null}
                        </p>
                        <p className="mt-0.5 text-[12.5px] leading-[1.5]" style={{ color: c.mute }}>
                            {agent.note}
                        </p>
                    </div>
                    {agent.pathSetting ? <TextField value={String(get(agent.pathSetting))} label={`${agent.name} program`} mono onChange={(value) => set(agent.pathSetting ?? "", value)} /> : null}
                </div>
            ))}
            <Rows section="agents" repo="" flash={flash} only={(setting) => setting.group !== "Installed"} />
            <Heading aside={`${subAgents.length} for every project`}>Sub-agents</Heading>
            {subAgents.map((agent) => (
                <div key={agent.name} className="flex items-center gap-4 py-2.5">
                    <div className="min-w-0 flex-1">
                        <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                            <span className="font-[family-name:var(--code-font)] text-[12.5px]">{agent.name}</span>
                        </p>
                        <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                            {agent.description}
                        </p>
                    </div>
                    <span className="shrink-0 text-[12.5px]" style={{ color: c.soft }}>
                        {agent.family}, {agent.model}
                    </span>
                </div>
            ))}
        </>
    );
}

function MachinesSection({ flash }: { flash?: string }) {
    const { get } = useSettings();
    const size = loadHistorySize((id) => get(id, ""));
    const always = get("machines.load.minutesFor", "") === "always";
    return (
        <>
            {machines.map((machine) => {
                const Icon = machine.model === "Mac Studio" ? Monitor : Laptop;
                return (
                    <div key={machine.id} className="flex items-center gap-3.5 py-3">
                        <span className="flex size-9 items-center justify-center rounded-[10px]" style={{ background: c.press, color: c.soft }}>
                            <Icon size={17} strokeWidth={stroke} />
                        </span>
                        <div className="min-w-0 flex-1">
                            <p className="text-[13.5px] leading-5" style={{ color: c.text }}>
                                {hosts[machine.id].name}
                                <span className="ml-2 text-[12.5px]" style={{ color: c.mute }}>
                                    {machine.model}
                                </span>
                            </p>
                            <p className="text-[12.5px] leading-[18px]" style={{ color: c.mute }}>
                                {machine.detail}, {machine.engine}, {workspaceCount(machine.id)} workspaces
                            </p>
                        </div>
                        <span className="flex shrink-0 items-center gap-2 text-[12.5px] tabular-nums" style={{ color: c.soft }}>
                            <span className="size-[7px] rounded-full" style={{ background: c.green }} />
                            {machine.status === "this" ? "Running here" : `Connected, ${machine.latency}`}
                        </span>
                    </div>
                );
            })}
            <Rows section="machines" repo="" flash={flash} asides={{ "Load history": `${size < 1 ? "Under 1 MB" : `About ${Math.round(size)} MB`} on each Mac${always ? " a year" : ""}` }} />
        </>
    );
}

function ShortcutsSection({ query }: { query: string }) {
    const { get } = useSettings();
    const send = get("chat.send") === "cmd" ? ["⌘", "Return"] : ["Return"];
    const list = [...shortcutList, { title: "Send a message", keys: send }, { title: "A new line in a message", keys: get("chat.send") === "cmd" ? ["Return"] : ["⇧", "Return"] }].filter((item) => !query || fuzzy(query, item.title));
    return (
        <>
            {list.map((item) => (
                <div key={item.title} className="flex h-10 items-center gap-4" style={{ boxShadow: `inset 0 -1px 0 ${c.line}` }}>
                    <span className="flex-1 text-[13.5px]" style={{ color: c.text }}>
                        {item.title}
                    </span>
                    <Keys keys={item.keys} />
                </div>
            ))}
        </>
    );
}

/** The window as the theme draws it, small, at the top of the Theme page: every change shows here as it is made. */
function ThemePreview() {
    const look = useThemeLook();
    const { syntax } = useLook();
    const { window: windowColor, sheet, text, soft, accent } = look.colors;
    const lines = look.split === "line";
    const line = look.line ?? `color-mix(in srgb, ${text} 9%, transparent)`;
    const radius = lines ? 0 : look.radius;
    const code = useMemo(() => highlight(tokenSample, "rank.ts", syntax), [syntax]);
    const faint = `color-mix(in srgb, ${soft} 55%, ${sheet})`;
    // The same layers as the app: the frame around the work steps back, the work is lit, panels apart float.
    const layers = surfacesOf(look);
    const panel = (first: boolean, work = false): CSSProperties => ({ background: work ? layers.work : layers.frame, borderRadius: radius, boxShadow: lines ? (first ? undefined : `inset 1px 0 0 ${line}`) : layers.panel });
    const tabs = (names: string[], work = false) => (
        <div className="flex shrink-0 items-stretch" style={{ height: "calc(var(--theme-tab-bar) * 0.7)", padding: `0 ${radius / 2}px 1px`, background: layers.frame, boxShadow: "inset 0 -1px var(--theme-tab-line)" }}>
            {names.map((name, index) => (
                <span
                    key={name}
                    className="flex items-center px-2.5 text-[11.5px]"
                    style={
                        index === 0
                            ? { color: text, background: layers.fillsTab ? (work ? layers.work : layers.frame) : "var(--theme-tab-active)", boxShadow: "var(--theme-tab-shadow)", borderRadius: "var(--theme-tab-radius)", margin: "min(calc(var(--theme-tab-margin-block) * 0.55), calc((var(--theme-tab-bar) * 0.7 - 19px) / 2)) var(--theme-tab-margin-inline)" }
                            : { color: soft, margin: "min(calc(var(--theme-tab-margin-block) * 0.55), calc((var(--theme-tab-bar) * 0.7 - 19px) / 2)) var(--theme-tab-margin-inline)" }
                    }
                >
                    {name}
                </span>
            ))}
        </div>
    );
    return (
        <div aria-hidden className="overflow-hidden rounded-[10px]" style={{ background: windowColor, boxShadow: "0 0 0 1px rgba(255,255,255,0.08), 0 14px 34px -14px rgba(0,0,0,0.7)" }}>
            <div className="flex h-[26px] items-center gap-[5px] px-2.5">
                {["#FF5F57", "#FEBC2E", "#28C840"].map((color) => (
                    <span key={color} className="size-[7px] rounded-full" style={{ background: color }} />
                ))}
                <span className="ml-2 text-[11px] font-semibold" style={{ color: text }}>
                    Standings tie-break
                </span>
                <span className="text-[10.5px]" style={{ color: soft }}>
                    bern/standings-tie-break
                </span>
            </div>
            <div className="flex h-[150px]" style={lines ? { borderTop: `1px solid ${line}` } : { padding: `0 ${look.gap}px ${look.gap}px`, gap: look.gap }}>
                <div className="flex w-[132px] shrink-0 flex-col overflow-hidden" style={panel(true)}>
                    {tabs(["Sidebar"])}
                    <div className="flex flex-col gap-px px-1.5 pt-1 text-[11px]">
                        {["Standings tie-break", "Conductor IDE", "Strava TOS"].map((name, index) => (
                            <span key={name} className="flex h-[22px] items-center gap-1.5 truncate rounded-[5px] px-1.5" style={{ color: index === 0 ? text : soft, background: index === 0 ? "var(--theme-press)" : undefined }}>
                                <span className="size-[5px] shrink-0 rounded-full" style={{ background: index === 0 ? accent : faint }} />
                                {name}
                            </span>
                        ))}
                    </div>
                </div>
                <div className="flex min-w-0 flex-1 flex-col overflow-hidden" style={panel(false, true)}>
                    {tabs(["rank.ts", "Review before merge"], true)}
                    <div className="whitespace-pre pt-1 font-[family-name:var(--code-font)] text-[10.5px] leading-[17px]">
                        {code.map((tokens, index) => (
                            <div key={index} className="flex">
                                <span className="w-[30px] shrink-0 pr-2.5 text-right" style={{ color: faint }}>
                                    {index + 1}
                                </span>
                                <span>
                                    {tokens.map((token, at) => (
                                        <span key={at} style={{ color: token.color, fontStyle: token.italic ? "italic" : undefined }}>
                                            {token.content}
                                        </span>
                                    ))}
                                </span>
                            </div>
                        ))}
                    </div>
                </div>
                <div className="flex w-[150px] shrink-0 flex-col overflow-hidden" style={panel(false)}>
                    {tabs(["Changes", "Files"])}
                    <div className="flex flex-col gap-px px-1.5 pt-1 text-[11px]">
                        {[
                            ["rank.ts", "+7", "−2"],
                            ["rank.test.ts", "+18", "−0"],
                            ["route.ts", "+1", "−0"],
                        ].map(([name, added, removed], index) => (
                            <span key={name} className="flex h-[22px] items-center gap-1.5 rounded-[5px] px-1.5" style={{ color: index === 0 ? text : soft, background: index === 0 ? "var(--theme-press)" : undefined }}>
                                <span className="min-w-0 flex-1 truncate">{name}</span>
                                <span className="tabular-nums" style={{ color: c.green }}>
                                    {added}
                                </span>
                                <span className="tabular-nums" style={{ color: "#E5857B" }}>
                                    {removed}
                                </span>
                            </span>
                        ))}
                    </div>
                </div>
            </div>
        </div>
    );
}

/** Every row of the Theme page that can be changed, apart from the choice of theme. */
const themeRows = settings.filter((setting) => setting.section === "theme" && setting.id !== "theme.preset");

/** The Theme page: the window in small, the themes, then how panels meet, the colors, and the colors of code. */
function ThemeSection({ flash, repo }: { flash?: string; repo: string }) {
    const look = useThemeLook();
    const { code } = useCustoms();
    const { changed, state } = useSettings();
    // What differs from the defaults on this page: the theme in front as it was made, the code colors as their scheme has them.
    const syntaxChanged = state.values["appearance.syntax"] !== undefined && state.values["appearance.syntax"] !== settingById.get("appearance.syntax")?.initial;
    const changes = themeRows.filter((setting) => (setting.id === "appearance.syntax" ? syntaxChanged : changed(setting.id))).length;
    const resetPage = () => {
        resetTheme(look.theme.id);
        resetCode();
        update((now) => {
            const { "appearance.syntax": _syntax, ...values } = now.values;
            return { values };
        });
        say(`${look.theme.name} is back to its defaults`);
    };
    const link = "rounded-sm transition-colors duration-150 hover:text-[var(--text)]";
    const themeReset = Object.keys(look.custom).length ? (
        <button type="button" onClick={() => resetTheme(look.theme.id)} className={link}>
            Reset {look.theme.name}
        </button>
    ) : null;
    return (
        <>
            {/* The title, the way back to the defaults and the preview stay in view while the rows scroll under them. */}
            <div className="sticky top-0 z-[2] -mx-6 -mt-[18px] px-6 pb-5 pt-[18px]" style={{ background: c.dialog }}>
                <div className="flex h-[30px] items-center gap-2 pb-3 box-content">
                    <h2 className="text-[15px] font-medium">Theme</h2>
                    <span className="text-[12.5px]" style={{ color: c.mute }}>
                        {look.theme.name}
                        {changes ? `, ${changes} ${changes === 1 ? "change" : "changes"}` : ", as made"}
                    </span>
                    <button
                        type="button"
                        onClick={resetPage}
                        disabled={!changes}
                        title={changes ? `${look.theme.name} as it was made, and the code colors as their scheme has them` : "Nothing is changed on this page"}
                        className="ml-auto flex h-[30px] items-center gap-2 rounded-[8px] px-3 text-[12.5px] transition-[background-color,color,opacity] duration-150 enabled:hover:bg-[var(--press)] disabled:opacity-40"
                        style={{ background: c.tint, color: c.text, boxShadow: `inset 0 0 0 1px ${c.line}` }}
                    >
                        <RotateCcw size={13} strokeWidth={stroke} style={{ color: c.soft }} />
                        Reset to defaults
                    </button>
                </div>
                <ThemePreview />
            </div>
            <Rows
                section="theme"
                repo={repo}
                flash={flash}
                asides={{
                    Panels: themeReset,
                    Colors: themeReset,
                    "Code colors": Object.keys(code).length ? (
                        <button type="button" onClick={resetCode} className={link}>
                            Reset code colors
                        </button>
                    ) : null,
                }}
            />
        </>
    );
}

/** Status bar: the bar itself, live, above its rows; then one click for a set of items, then every item on its own. */
function StatusBarSection({ flash }: { flash?: string }) {
    const { get, set } = useSettings();
    const on = catalog.filter((item) => get(itemKey(item.id)) === true).map((item) => item.id);
    const current = presets.find((preset) => preset.items.length === on.length && preset.items.every((id) => on.includes(id)));
    const hidden = get("statusBar.show") !== true;
    return (
        <>
            {/* The bottom of a window, with its bar as it is now. Zoomed out a little, so the whole width fits the page. */}
            <div className="relative overflow-hidden rounded-[12px]" style={{ background: c.window, boxShadow: `inset 0 0 0 1px ${c.line}` }}>
                <div className="flex h-[54px] gap-[6px] px-[6px] pt-[6px]" aria-hidden>
                    <div className="w-[22%] rounded-t-[8px]" style={{ background: "var(--theme-frame, rgba(255,255,255,0.03))" }} />
                    <div className="flex-1 rounded-t-[8px]" style={{ background: "var(--theme-work, rgba(255,255,255,0.04))" }} />
                    <div className="w-[28%] rounded-t-[8px]" style={{ background: "var(--theme-frame, rgba(255,255,255,0.03))" }} />
                </div>
                <div className={hidden ? "opacity-40" : ""} style={{ zoom: 0.72 }}>
                    <StatusBar actions={{ focus: () => undefined }} preview />
                </div>
                {hidden ? (
                    <span className="absolute right-3 top-3 rounded-full px-2.5 py-1 text-[12px]" style={{ background: c.menu, color: c.soft }}>
                        Hidden
                    </span>
                ) : null}
            </div>
            <p className="pb-1 pt-2.5 text-[12.5px]" style={{ color: c.mute }}>
                Right-click the bar to turn items on and off from the window.
            </p>
            <Rows section="statusbar" repo="" flash={flash} only={(setting) => setting.id === "statusBar.show" || setting.id === "statusBar.style"} />
            <Heading>What it shows</Heading>
            <div role="radiogroup" aria-label="Sets of items" className="flex flex-wrap gap-1.5 pb-2 pt-1.5">
                {presets.map((preset) => {
                    const chosen = current?.id === preset.id;
                    return (
                        <button
                            key={preset.id}
                            type="button"
                            role="radio"
                            aria-checked={chosen}
                            title={preset.note}
                            onClick={() => {
                                for (const item of catalog) set(itemKey(item.id), preset.items.includes(item.id));
                                say(`Status bar: ${preset.label}`);
                            }}
                            className={`flex h-[30px] items-center gap-1.5 rounded-[8px] px-3 text-[13px] transition-colors duration-150 ${chosen ? "" : "hover:bg-white/[0.1]"}`}
                            style={{ background: chosen ? c.blue : "rgba(255,255,255,0.06)", color: chosen ? "#fff" : c.text }}
                        >
                            {chosen ? <Check size={13} strokeWidth={2} /> : null}
                            {preset.label}
                        </button>
                    );
                })}
                <span className="flex h-[30px] items-center pl-1.5 text-[12.5px]" style={{ color: c.mute }}>
                    {current ? current.note : `${on.length} of ${catalog.length} items, your own set`}
                </span>
            </div>
            <Rows section="statusbar" repo="" flash={flash} only={(setting) => setting.id.startsWith("statusBar.item.")} />
        </>
    );
}

const sectionNotes: Partial<Record<SectionId, string>> = { usage: `${claudeAccounts.length} accounts`, vault: "API keys" };

function SettingsDialog() {
    const { dialog } = useStore();
    const { workspace } = useIde();
    const ref = useRef<HTMLDialogElement>(null);
    const paneRef = useRef<HTMLDivElement>(null);
    const [section, setSection] = useState<SectionId>("appearance");
    const [query, setQuery] = useState("");
    const [flash, setFlash] = useState<string | undefined>(undefined);
    const searchRef = useRef<HTMLInputElement>(null);

    useEffect(() => {
        const element = ref.current;
        if (!element) return;
        if (dialog && !element.open) element.showModal();
        if (!dialog && element.open) element.close();
        if (!dialog) return;
        setSection(dialog.section);
        setQuery("");
        setFlash(dialog.focus);
        // A setting asked for by name comes into view and glows for a moment.
        const timer = window.setTimeout(() => setFlash(undefined), 1400);
        requestAnimationFrame(() => {
            if (dialog.focus) document.getElementById(`v11-setting-${dialog.focus}`)?.scrollIntoView({ block: "center" });
            else paneRef.current?.scrollTo({ top: 0 });
        });
        if (!dialog.focus) searchRef.current?.focus();
        return () => window.clearTimeout(timer);
    }, [dialog]);

    const go = (id: SectionId) => {
        setSection(id);
        setQuery("");
        paneRef.current?.scrollTo({ top: 0 });
    };

    // Every word of the search appears in the row: its name, what it does, its keywords or its section.
    const words = query.toLowerCase().split(/\s+/).filter(Boolean);
    const found = words.length ? settings.filter((setting) => words.every((word) => `${setting.label} ${setting.description ?? ""} ${setting.keywords ?? ""} ${sectionOf(setting.section).label}`.toLowerCase().includes(word))) : null;
    const active = sectionOf(section);

    return (
        <dialog
            ref={ref}
            aria-label="Settings"
            onClose={closeSettings}
            onClick={(event) => {
                if (event.target === event.currentTarget) closeSettings();
            }}
            className="v11-dialog m-auto h-[min(780px,calc(100dvh-96px))] w-[min(1000px,calc(100vw-96px))] max-w-none overflow-hidden rounded-[14px] p-0 text-[13px]"
            style={{ background: c.dialog, color: c.text, boxShadow: `0 0 0 1px rgba(255,255,255,0.09), 0 40px 90px -20px rgba(0,0,0,0.75)` }}
        >
            {dialog ? (
                <div className="flex h-full flex-col">
                    <header className="flex h-[46px] shrink-0 items-center px-4" style={{ boxShadow: `inset 0 -1px 0 ${c.line}` }}>
                        <h2 className="text-[14.5px] font-medium">Settings</h2>
                        <button type="button" aria-label="Close settings" title="Close (Escape)" onClick={closeSettings} className="ml-auto flex size-7 items-center justify-center rounded-lg text-[var(--soft)] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]">
                            <X size={17} strokeWidth={stroke} />
                        </button>
                    </header>
                    <div className="flex min-h-0 flex-1">
                        <nav aria-label="Settings sections" className="flex w-[212px] shrink-0 flex-col p-3" style={{ boxShadow: `inset -1px 0 0 ${c.line}` }}>
                            <label className="mb-2 flex h-[34px] items-center gap-2.5 rounded-[9px] px-3 transition-shadow duration-150 focus-within:shadow-[inset_0_0_0_1px_rgba(255,255,255,0.14)]" style={{ background: c.field }}>
                                <Search size={15} strokeWidth={stroke} className="shrink-0" style={{ color: c.mute }} />
                                <input ref={searchRef} value={query} onChange={(event) => setQuery(event.target.value)} placeholder="Search" aria-label="Search settings" className="min-w-0 flex-1 bg-transparent text-[13.5px] outline-none placeholder:text-[var(--mute)]" style={{ color: c.text }} />
                            </label>
                            {sectionGroups.map((group, index) => (
                                <Fragment key={index}>
                                    {index > 0 ? <div className="mx-2.5 my-2 h-px" style={{ background: c.line }} /> : null}
                                    {group.map((item) => {
                                        const on = !found && item.id === section;
                                        const Icon = item.icon;
                                        return (
                                            <button
                                                key={item.id}
                                                type="button"
                                                onClick={() => go(item.id)}
                                                aria-current={on ? "page" : undefined}
                                                className={`flex h-8 w-full shrink-0 items-center gap-3 rounded-[8px] px-2.5 text-left text-[13.5px] transition-colors duration-150 ${on ? "" : "hover:bg-[var(--tint)]"}`}
                                                style={{ background: on ? c.press : undefined, color: c.text }}
                                            >
                                                <Icon size={16} strokeWidth={stroke} style={{ color: on ? c.text : c.soft }} />
                                                {item.label}
                                            </button>
                                        );
                                    })}
                                </Fragment>
                            ))}
                            <button
                                type="button"
                                onClick={() => {
                                    update(() => ({ values: {}, removed: [] }));
                                    resetCustoms();
                                    say("Every setting is back to its default");
                                }}
                                className="mt-auto flex h-8 items-center justify-between rounded-[8px] px-2.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--tint)] hover:text-[var(--text)]"
                                style={{ color: c.mute }}
                            >
                                Restore the defaults
                                <RotateCcw size={13} strokeWidth={stroke} />
                            </button>
                        </nav>
                        <div ref={paneRef} className="min-w-0 flex-1 overflow-y-auto">
                            <div className="max-w-[720px] px-6 pb-10 pt-[18px]">
                                {found ? (
                                    <>
                                        <div className="flex items-baseline gap-2 pb-3">
                                            <h2 className="text-[15px] font-medium">Results</h2>
                                            <span className="text-[12.5px]" style={{ color: c.mute }}>
                                                {found.length ? `${found.length} for “${query.trim()}”` : `nothing for “${query.trim()}”`}
                                            </span>
                                        </div>
                                        {sections
                                            .filter((item) => found.some((setting) => setting.section === item.id))
                                            .map((item, index) => (
                                                <section key={item.id}>
                                                    <Heading first={index === 0} aside={<button type="button" onClick={() => go(item.id)} className="rounded-sm transition-colors duration-150 hover:text-[var(--text)]">Open {item.label}</button>}>
                                                        {item.label}
                                                    </Heading>
                                                    {found
                                                        .filter((setting) => setting.section === item.id)
                                                        .map((setting) => (
                                                            <SettingRow key={setting.id} setting={setting} repo={workspace.repo} flash={false} />
                                                        ))}
                                                </section>
                                            ))}
                                        {!found.length ? (
                                            <p className="pt-6 text-[13.5px]" style={{ color: c.mute }}>
                                                Try another word, like font, model, branch or sound.
                                            </p>
                                        ) : null}
                                    </>
                                ) : (
                                    <>
                                        {/* The Theme page draws its own title, with its way back to the defaults. */}
                                        {section === "theme" ? null : (
                                            <div className="flex items-baseline gap-2 pb-3">
                                                <h2 className="text-[15px] font-medium">{section === "usage" ? "Your usage" : active.label}</h2>
                                                {sectionNotes[section] ? (
                                                    <span className="text-[12.5px]" style={{ color: c.mute }}>
                                                        {sectionNotes[section]}
                                                    </span>
                                                ) : null}
                                            </div>
                                        )}
                                        {section === "account" ? <AccountSection flash={flash} /> : null}
                                        {section === "usage" ? <UsageSection flash={flash} /> : null}
                                        {section === "approvals" ? <ApprovalsSection flash={flash} /> : null}
                                        {section === "projects" ? <ProjectsSection key={workspace.repo} flash={flash} /> : null}
                                        {section === "agents" ? <AgentsSection flash={flash} /> : null}
                                        {section === "machines" ? <MachinesSection flash={flash} /> : null}
                                        {section === "vault" ? <VaultSection /> : null}
                                        {section === "shortcuts" ? <ShortcutsSection query="" /> : null}
                                        {section === "theme" ? <ThemeSection flash={flash} repo={workspace.repo} /> : null}
                                        {section === "statusbar" ? <StatusBarSection flash={flash} /> : null}
                                        {["appearance", "chat", "editor", "terminal", "notifications"].includes(section) ? <Rows section={section} repo={workspace.repo} flash={flash} top /> : null}
                                    </>
                                )}
                            </div>
                        </div>
                    </div>
                    <Toast />
                </div>
            ) : null}
        </dialog>
    );
}

// The layer --------------------------------------------------------------------------------------------

/** Drawn in the Settings window while it is open: the window sits in the top layer, over everything else. */
function Toast() {
    const { toast } = useStore();
    const reduce = useReducedMotion();
    useEffect(() => {
        if (!toast) return;
        const timer = window.setTimeout(() => update(() => ({ toast: null })), 2400);
        return () => window.clearTimeout(timer);
    }, [toast]);
    return (
        <div className="pointer-events-none fixed inset-x-0 bottom-6 z-[70] flex justify-center" role="status" aria-live="polite">
            <AnimatePresence>
                {toast ? (
                    <motion.div
                        key={toast.key}
                        initial={{ opacity: 0, y: reduce ? 0 : 6 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, transition: { duration: reduce ? 0 : 0.12 } }}
                        transition={{ duration: reduce ? 0 : 0.16, ease }}
                        className="flex h-9 items-center gap-2.5 rounded-[10px] px-3.5 text-[13px]"
                        style={{ background: c.menu, boxShadow: shadow, color: c.text }}
                    >
                        <Check size={14} strokeWidth={2} style={{ color: c.green }} />
                        {toast.text}
                    </motion.div>
                ) : null}
            </AnimatePresence>
        </div>
    );
}

const dialogCss = `
.v11-dialog { opacity: 1; transform: none; transition: opacity 160ms cubic-bezier(.2,0,0,1), transform 160ms cubic-bezier(.2,0,0,1), overlay 160ms allow-discrete, display 160ms allow-discrete; }
.v11-dialog:not([open]) { opacity: 0; transform: scale(.98); }
@starting-style { .v11-dialog[open] { opacity: 0; transform: scale(.98); } }
.v11-dialog::backdrop { background: rgba(10,10,9,0); transition: background-color 160ms, overlay 160ms allow-discrete, display 160ms allow-discrete; }
.v11-dialog[open]::backdrop { background: rgba(8,8,7,0.72); }
@starting-style { .v11-dialog[open]::backdrop { background: rgba(10,10,9,0); } }
.v11-dialog button:focus-visible, .v11-dialog [role="option"]:focus-visible { outline: 2px solid rgba(237,236,234,0.6); outline-offset: 1px; }
.v11-range { -webkit-appearance: none; appearance: none; height: 20px; background: transparent; cursor: pointer; }
.v11-range::-webkit-slider-runnable-track { height: 4px; border-radius: 999px; background: linear-gradient(to right, #4F86EC var(--fill), rgba(255,255,255,0.14) var(--fill)); }
.v11-range::-moz-range-track { height: 4px; border-radius: 999px; background: linear-gradient(to right, #4F86EC var(--fill), rgba(255,255,255,0.14) var(--fill)); }
.v11-range::-webkit-slider-thumb { -webkit-appearance: none; width: 16px; height: 16px; margin-top: -6px; border-radius: 50%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.45); transition: transform 120ms; }
.v11-range::-moz-range-thumb { width: 16px; height: 16px; border: 0; border-radius: 50%; background: #fff; box-shadow: 0 1px 3px rgba(0,0,0,0.45); }
.v11-range:active::-webkit-slider-thumb { transform: scale(1.08); }
.v11-range:focus-visible { outline: none; }
.v11-range:focus-visible::-webkit-slider-thumb { box-shadow: 0 0 0 3px rgba(79,134,236,0.55), 0 1px 3px rgba(0,0,0,0.45); }
@media (prefers-reduced-motion: reduce) { .v11-dialog, .v11-dialog::backdrop { transition: none; } }
`;

/** The palette, the Settings window, the little confirmation, and their shortcuts. Render it once inside #v11-root. */
export function PaletteLayer({ actions }: { actions: DockActions }) {
    const { palette, dialog } = useStore();
    const { goBack, canGoBack } = useIde();

    useEffect(() => {
        const onKey = (event: KeyboardEvent) => {
            const mod = event.metaKey || event.ctrlKey;
            const take = () => {
                event.preventDefault();
                event.stopPropagation();
            };
            // ⌘P is the browser's Print. Here it finds a file, as in VS Code.
            if (mod && !event.altKey && event.code === "KeyP") {
                take();
                return openPalette(event.shiftKey ? ">" : "");
            }
            if (event.key === "F1") {
                take();
                return openPalette(">");
            }
            if (event.metaKey && !event.shiftKey && event.key === ",") {
                take();
                return current().dialog ? closeSettings() : openSettings();
            }
            if (mod && event.shiftKey && event.code === "KeyO") {
                take();
                return openPalette("@");
            }
            if (event.ctrlKey && !event.metaKey && event.code === "KeyG") {
                take();
                return openPalette(":");
            }
            if (event.ctrlKey && !event.metaKey && event.key === "-" && canGoBack) {
                take();
                goBack();
            }
        };
        window.addEventListener("keydown", onKey, true);
        return () => window.removeEventListener("keydown", onKey, true);
    }, [goBack, canGoBack]);

    return (
        <>
            <style>{dialogCss}</style>
            <AnimatePresence>{palette ? <CommandPalette key={palette.key} initial={palette.text} actions={actions} /> : null}</AnimatePresence>
            <SettingsDialog />
            {dialog ? null : <Toast />}
        </>
    );
}
