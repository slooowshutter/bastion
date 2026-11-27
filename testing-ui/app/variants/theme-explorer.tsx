"use client";

import { useEffect, useMemo, useSyncExternalStore } from "react";
import type { TokenColors, TokenRole } from "../shared/highlight";
import { VariantSwitcher } from "../shared/variant-switcher";
import { setLayout } from "../notion-layout/store";
import "./theme-explorer.css";

export type Shape = "cursor" | "framed" | "soft" | "capsule" | "underline" | "affect" | "notion";
/** Panels apart on the window color, or flush with one line between them, as in VS Code and Cursor. */
export type Split = "gap" | "line";
export type Theme = {
    id: string;
    name: string;
    note: string;
    shape: Shape;
    colors: [string, string, string, string, string, string];
    /** The headline face of the theme, a key of `faces`. The landing page reads it; the app keeps its own interface font unless `ui` is set. */
    display: string;
    /** Set when the theme also changes the interface font of the app. */
    ui?: string;
    /** The theme's own depth, out of 100, when it is not `DEPTH`. */
    depth?: number;
    /** Each panel is one flat block, tab bar and all, and chats and files sit darker than the rest: Depth sets how far apart. Nothing lifts. */
    sunk?: boolean;
    /** As in Conductor: the Sidebar runs the full height of the window and never moves, and the tools always stay open. The other tabs still move. */
    fixed?: boolean;
};

// Every face is loaded in layout.tsx. A theme names one for headlines, so a change of theme changes the type too.
const faces: Record<string, string> = {
    system: '-apple-system, BlinkMacSystemFont, "SF Pro Display", system-ui, sans-serif',
    rounded: 'ui-rounded, "SF Pro Rounded", -apple-system, system-ui, sans-serif',
    "new-york": 'ui-serif, "New York", Georgia, serif',
    inter: "var(--nf-inter), system-ui, sans-serif",
    geist: "var(--nf-geist), system-ui, sans-serif",
    jetbrains: "var(--nf-jetbrains), ui-monospace, monospace",
    newsreader: "var(--nf-newsreader), Georgia, serif",
    "source-serif": "var(--nf-source-serif), Georgia, serif",
    "instrument-serif": "var(--nf-instrument-serif), Georgia, serif",
    fraunces: "var(--nf-fraunces), Georgia, serif",
    "dm-sans": "var(--nf-dm-sans), system-ui, sans-serif",
    manrope: "var(--nf-manrope), system-ui, sans-serif",
    jakarta: "var(--nf-jakarta), system-ui, sans-serif",
    bricolage: "var(--nf-bricolage), system-ui, sans-serif",
    figtree: "var(--nf-figtree), system-ui, sans-serif",
    "instrument-sans": "var(--nf-instrument-sans), system-ui, sans-serif",
};

export const themes: Theme[] = [
    { id: "cursor", name: "Cursor", note: "Flush square tabs with a blue edge and quiet panels.", shape: "cursor", colors: ["#151515", "#1f1f1f", "#2b2b2b", "#e9e9e9", "#a5a5a5", "#3ba3f5"], display: "geist" },
    { id: "graphite", name: "Graphite", note: "Soft inset panels and familiar rounded tabs.", shape: "soft", colors: ["#161615", "#1e1e1d", "#30302e", "#edecea", "#a9a8a4", "#d9c7a5"], display: "system" },
    { id: "slate", name: "Slate", note: "Cool slate panels, crisp borders and compact tabs.", shape: "framed", colors: ["#15191e", "#20262d", "#303945", "#e2e9f0", "#a2afbd", "#8cbcf4"], display: "manrope" },
    { id: "midnight", name: "Midnight", note: "Deep navy surfaces with a fine electric-blue underline.", shape: "underline", colors: ["#101827", "#172338", "#253851", "#e4edf9", "#a3b3c9", "#76b8ff"], display: "jakarta" },
    { id: "obsidian", name: "Obsidian", note: "Near-black chrome and high-contrast floating tabs.", shape: "capsule", colors: ["#0d0d0e", "#181819", "#303034", "#f2f2f2", "#b0b0b4", "#d5d4de"], display: "bricolage" },
    { id: "forest", name: "Forest", note: "Moss-toned surfaces with a grounded, square frame.", shape: "cursor", colors: ["#131b17", "#1b2922", "#2d4035", "#e4efe6", "#a5b8aa", "#8bd49c"], display: "fraunces" },
    { id: "clay", name: "Clay", note: "Warm charcoal, terracotta highlights and softened corners.", shape: "soft", colors: ["#1d1715", "#29201d", "#40312c", "#f2e8df", "#baa99e", "#e2a77e"], display: "newsreader" },
    { id: "plum", name: "Plum", note: "Deep plum panels and a violet tab underline.", shape: "underline", colors: ["#1a1520", "#261e2d", "#3c3046", "#f0e8f2", "#b8a8bb", "#d3a3e9"], display: "instrument-serif" },
    { id: "ocean", name: "Ocean", note: "Petrol blues, rounded controls and a cool aqua accent.", shape: "capsule", colors: ["#101b20", "#182a31", "#29414a", "#e0eff0", "#9db9bc", "#83d1cf"], display: "figtree" },
    { id: "industrial", name: "Industrial", note: "Square graphite with a strong amber edge.", shape: "framed", colors: ["#181817", "#252522", "#383834", "#f0eee5", "#b8b6a9", "#e4bb68"], display: "bricolage" },
    { id: "ember", name: "Ember", note: "Burnished brown surfaces and a copper active tab.", shape: "cursor", colors: ["#201716", "#2b201e", "#41312d", "#f4e8e2", "#bba8a0", "#ec9d79"], display: "source-serif" },
    { id: "moon", name: "Moon", note: "Neutral grey with airy controls and a silver accent.", shape: "capsule", colors: ["#1a1b1f", "#25262c", "#3b3d46", "#edeef3", "#b3b5c0", "#c4cbdd"], display: "rounded" },
    { id: "evergreen", name: "Evergreen", note: "Dark spruce with framed panels and mint details.", shape: "framed", colors: ["#101c1a", "#1b2a27", "#2d413c", "#e3f0e9", "#a2bcb0", "#98dcb8"], display: "dm-sans" },
    { id: "wine", name: "Wine", note: "Burgundy-tinted surfaces with softly raised tabs.", shape: "soft", colors: ["#20171b", "#2d2026", "#433139", "#f2e8eb", "#bea9af", "#df9cad"], display: "new-york" },
    { id: "ultraviolet", name: "Ultraviolet", note: "Ink-purple panels with a sharp lavender edge.", shape: "cursor", colors: ["#171524", "#211e32", "#332e4b", "#ece9f9", "#aca6c2", "#b6a2ff"], display: "instrument-sans" },
    { id: "sandstone", name: "Sandstone", note: "Warm stone greys and gentle, pill-shaped controls.", shape: "capsule", colors: ["#1c1a17", "#292620", "#403b32", "#f0ece1", "#b9b1a0", "#e2c48b"], display: "fraunces" },
    { id: "fjord", name: "Fjord", note: "Muted blue-grey with a clean underline and flat panels.", shape: "underline", colors: ["#182027", "#222e38", "#344554", "#e5edf1", "#a6b6c1", "#98c8df"], display: "inter" },
    { id: "olive", name: "Olive", note: "Earthy olive chrome with a precise framed tab bar.", shape: "framed", colors: ["#191b16", "#272a21", "#3b4032", "#edefe4", "#b5b9a6", "#c6d68f"], display: "manrope" },
    { id: "rosewood", name: "Rosewood", note: "Dusty rose accents on warm, rounded charcoal.", shape: "soft", colors: ["#21191a", "#302326", "#463438", "#f3e9e9", "#bea9ac", "#e5a9ae"], display: "newsreader" },
    { id: "terminal", name: "Terminal", note: "Flat black panels, square tabs and a green edge.", shape: "cursor", colors: ["#101512", "#19211b", "#2b3a2d", "#e0eee1", "#a1b5a3", "#88dc98"], display: "jetbrains" },
    // affectUI's own dark palette, radii and face (Inter), so its blocks sit in the app as they were drawn.
    // Notion's own dark theme: its warm greys (the page darker than the sidebar around it), flush panels, quiet tabs, one blue.
    { id: "notion", name: "Notion", note: "Notion's warm greys, flush panels and quiet tabs with a line under the one in front.", shape: "notion", colors: ["#252525", "#191919", "#262626", "#d4d4d4", "#9b9b9b", "#2383e2"], display: "system" },
    { id: "affect", name: "Affect", note: "affectUI's near-black, soft 16 px cards, Inter and one blue.", shape: "affect", colors: ["#0c0c0d", "#141415", "#222225", "#ededed", "#a1a1a6", "#4d8dff"], display: "inter", ui: "inter" },
    // No look at all, laid out as Conductor: plain greys, a fixed Sidebar, a darker center, flush panels with one line between them.
    { id: "none", name: "None", note: "Plain greys as in Conductor: a fixed Sidebar, a darker center, tabs that still move.", shape: "notion", colors: ["#212121", "#161616", "#2c2c2c", "#e6e6e6", "#9d9d9d", "#d4d4d4"], display: "system", depth: 100, sunk: true, fixed: true },
];

// The shape of a theme: its corners, its tabs, and how its panels meet. A flush tab draws a line on both of its sides,
// and the line under the tabs closes it; an underline sits on that line, as in Conductor.
// `bar` is the height of the tab bar: tabs that fill it are compact, as in Cursor; floating tabs need room around them.
// `active: "surface"` fills the tab in front with the color of its own panel, so it opens into what it shows, as in VS Code.
const shapes: Record<Shape, { label: string; note: string; panel: number; tab: string; block: string; inline: string; button: string; shadow: string; active: string; split: Split; gap: number; bar: number }> = {
    cursor: { label: "Flush", note: "Square tabs with a colored top edge", panel: 2, tab: "0", block: "0px", inline: "0px", button: "3px", shadow: "inset 0 2px var(--theme-accent), inset 1px 0 var(--theme-line), inset -1px 0 var(--theme-line)", active: "surface", split: "line", gap: 8, bar: 35 },
    framed: { label: "Framed", note: "Outlined tabs with a colored top edge", panel: 5, tab: "0", block: "5px", inline: "2px", button: "4px", shadow: "inset 0 0 0 1px var(--theme-line), inset 0 2px var(--theme-accent)", active: "var(--theme-raised)", split: "gap", gap: 8, bar: 44 },
    soft: { label: "Soft", note: "Rounded tabs on a lighter fill", panel: 14, tab: "8px", block: "8px", inline: "1px", button: "8px", shadow: "none", active: "var(--theme-raised)", split: "gap", gap: 8, bar: 44 },
    capsule: { label: "Pill", note: "Round outlined tabs", panel: 18, tab: "999px", block: "7px", inline: "3px", button: "999px", shadow: "inset 0 0 0 1px var(--theme-line)", active: "var(--theme-raised)", split: "gap", gap: 8, bar: 44 },
    affect: { label: "Card", note: "Outlined tabs with soft corners", panel: 16, tab: "9px", block: "8px", inline: "2px", button: "9px", shadow: "inset 0 0 0 1px var(--theme-line)", active: "var(--theme-raised)", split: "gap", gap: 8, bar: 44 },
    // Notion's view tabs: a soft pill on hover, and a line in the text color under the tab in front (theme-explorer.css draws it in the dock).
    notion: { label: "Notion", note: "Quiet tabs with a line in the text color under the one in front", panel: 0, tab: "6px", block: "6px", inline: "1px", button: "6px", shadow: "inset 0 -2px var(--theme-text)", active: "transparent", split: "line", gap: 8, bar: 40 },
    underline: { label: "Underline", note: "A colored line under the tab in front", panel: 6, tab: "0", block: "0px", inline: "2px", button: "5px", shadow: "inset 0 -1px var(--theme-accent), 0 1px var(--theme-accent)", active: "transparent", split: "line", gap: 8, bar: 35 },
};

export const tabStyles = (Object.keys(shapes) as Shape[]).map((id) => ({ id, label: shapes[id].label, note: shapes[id].note }));

export const STORAGE_KEY = "pitwall-themes.variant";

// The theme in front, and what the owner changed of each theme, live outside React, so the picker, Settings,
// the landing page's swatches and another window can all set them.
const themeListeners = new Set<() => void>();
const notify = () => themeListeners.forEach((listener) => listener());
const subscribe = (listener: () => void) => {
    themeListeners.add(listener);
    return () => themeListeners.delete(listener);
};
let chosen: string | null = null;
const readTheme = () => {
    if (chosen) return chosen;
    // A link with ?theme=<id> opens the app in that theme, and keeps it.
    const asked = typeof window === "undefined" ? null : new URLSearchParams(window.location.search).get("theme");
    if (asked && themes.some((theme) => theme.id === asked)) window.localStorage.setItem(STORAGE_KEY, asked);
    const saved = typeof window === "undefined" ? null : window.localStorage.getItem(STORAGE_KEY);
    chosen = saved && themes.some((theme) => theme.id === saved) ? saved : themes[0].id;
    return chosen;
};
export function setTheme(id: string, persist = true) {
    if (!themes.some((theme) => theme.id === id)) return;
    chosen = id;
    if (persist) window.localStorage.setItem(STORAGE_KEY, id);
    // The Notion theme is a preset of all three: its colors, its tabs, and the Notion layout. Another theme keeps the layout.
    if (id === "notion" && persist) setLayout("notion");
    notify();
}
/** The id of the theme in front. */
export const useTheme = () => useSyncExternalStore(subscribe, readTheme, () => themes[0].id);

// What the owner changed ----------------------------------------------------------------------------------

export type ColorKey = "window" | "sheet" | "raised" | "text" | "soft" | "accent";
/** The six colors of a theme, in the order of `Theme.colors`. */
export const colorKeys: ColorKey[] = ["window", "sheet", "raised", "text", "soft", "accent"];

/** What the owner changed of one theme. A missing key is the theme's own value. */
export type Custom = { split?: Split; gap?: number; radius?: number; shape?: Shape; line?: string; /** False hides the line under the tabs. */ tabLine?: boolean; /** The height of the tab bar, in px. */ tabBar?: number; /** 0 to 100: how far the frame steps back from the work, and how much cards lift. 0 is one flat color. */ depth?: number; colors?: Partial<Record<ColorKey, string>> };
/** Changes of each theme by id, and the colors of code, which go with every theme. */
type Customs = { themes: Record<string, Custom>; code: TokenColors };

const CUSTOM_KEY = "pitwall-themes.custom";
const noCustoms: Customs = { themes: {}, code: {} };
let customs: Customs | null = null;

function readCustoms(): Customs {
    if (customs) return customs;
    if (typeof window === "undefined") return noCustoms;
    try {
        const saved = JSON.parse(window.localStorage.getItem(CUSTOM_KEY) ?? "null") as Partial<Customs> | null;
        customs = { themes: saved?.themes ?? {}, code: saved?.code ?? {} };
    } catch (error) {
        console.warn("The saved theme changes could not be read, so each theme shows as it was made.", error);
        customs = noCustoms;
    }
    return customs;
}

function writeCustoms(next: Customs) {
    customs = next;
    window.localStorage.setItem(CUSTOM_KEY, JSON.stringify(next));
    notify();
}

/** Drops the keys set to undefined, so a value set back to the theme's own reads as unchanged. */
const clean = <T extends object>(value: T): T => Object.fromEntries(Object.entries(value).filter(([, item]) => item !== undefined)) as T;

/** Changes one theme. A key set to undefined goes back to the theme's own value. */
export function customize(themeId: string, patch: Custom) {
    const now = readCustoms();
    const before = now.themes[themeId] ?? {};
    const colors = clean({ ...before.colors, ...patch.colors });
    const next = clean({ ...before, ...patch, colors: Object.keys(colors).length ? colors : undefined });
    const themesNext = { ...now.themes, [themeId]: next };
    if (!Object.keys(next).length) delete themesNext[themeId];
    writeCustoms({ ...now, themes: themesNext });
}

/** Sets the color of one kind of code token, or gives it back to the code colors with undefined. */
export function setCodeColor(role: TokenRole, color: string | undefined) {
    const now = readCustoms();
    writeCustoms({ ...now, code: clean({ ...now.code, [role]: color }) });
}

/** Every theme as it was made, and the code colors as their scheme has them. */
export const resetCustoms = () => writeCustoms(noCustoms);
export function resetTheme(themeId: string) {
    const { [themeId]: _dropped, ...rest } = readCustoms().themes;
    writeCustoms({ ...readCustoms(), themes: rest });
}
export const resetCode = () => writeCustoms({ ...readCustoms(), code: {} });

export const useCustoms = () => useSyncExternalStore(subscribe, readCustoms, () => noCustoms);

/** A theme with the owner's changes on top. */
export type ThemeLook = { theme: Theme; shape: Shape; split: Split; gap: number; radius: number; colors: Record<ColorKey, string>; /** The owner's line color, if any; otherwise the text at 9%. */ line?: string; /** A full line between the tabs and what they show. */ tabLine: boolean; tabBar: number; depth: number; custom: Custom };

export function lookOf(theme: Theme, custom: Custom = {}): ThemeLook {
    const shape = custom.shape ?? theme.shape;
    const base = shapes[shape];
    const colors = Object.fromEntries(colorKeys.map((key, index) => [key, custom.colors?.[key] ?? theme.colors[index]])) as Record<ColorKey, string>;
    return { theme, shape, split: custom.split ?? base.split, gap: custom.gap ?? base.gap, radius: custom.radius ?? base.panel, colors, line: custom.line, tabLine: custom.tabLine ?? true, tabBar: custom.tabBar ?? base.bar, depth: custom.depth ?? theme.depth ?? DEPTH, custom };
}

/** How much depth a theme has until the owner changes it, out of 100. */
export const DEPTH = 70;

/**
 * The layers of a theme, made from its own six colors, so every theme and every change of one has them, as in VS Code,
 * Cursor and Conductor: the window at the back; the frame (tab bars, and the panels around the work) a step in front of it;
 * the work (chats, files, pages) in the theme's panel color, a touch lighter; cards that lift off it with a light top edge
 * and a soft shadow. Depth 0 is the theme's colors as they are, one flat color.
 */
export function surfacesOf(look: ThemeLook) {
    const d = look.depth / 100;
    const { window: back, sheet, raised, text } = look.colors;
    const [r, g, b] = channels(text);
    const light = (alpha: number) => `rgba(${r},${g},${b},${(alpha * d).toFixed(3)})`;
    const dark = (alpha: number) => `rgba(0,0,0,${(alpha * d).toFixed(3)})`;
    const fillsTab = shapes[look.shape].active === "surface";
    if (look.theme.sunk) return { frame: mix(back, sheet, d), fillsTab, work: sheet, panel: "inset 0 0 0 1px var(--theme-line)", card: "0 0 #0000" };
    return {
        frame: mix(back, sheet, 0.8 * d),
        /** The tab in front takes the color of its own panel (flush tabs). */
        fillsTab,
        work: mix(raised, sheet, 0.22 * d),
        /** Panels apart float on the window: their outline, a lit top edge and a shadow under them. */
        panel: `inset 0 0 0 1px var(--theme-line), inset 0 1px 0 ${light(0.06)}, 0 1px 2px ${dark(0.45)}, 0 18px 40px -22px ${dark(0.9)}`,
        /** A card on the work: a fine edge, lit on top, and a shadow close under it. */
        card: `inset 0 0 0 1px ${light(0.07)}, inset 0 1px 0 ${light(0.06)}, 0 1px 2px ${dark(0.3)}, 0 12px 28px -16px ${dark(0.75)}`,
    };
}

/** The theme in front, as the owner changed it. */
export function useThemeLook(): ThemeLook {
    const id = useTheme();
    const { themes: changes } = useCustoms();
    return useMemo(() => lookOf(themes.find((theme) => theme.id === id) ?? themes[0], changes[id]), [id, changes]);
}

// Colors as text ----------------------------------------------------------------------------------------------

const channels = (hex: string) => {
    const six = toHex6(hex);
    return [1, 3, 5].map((at) => parseInt(six.slice(at, at + 2), 16));
};
/** #rgb, #rrggbb or #rrggbbaa as #rrggbb, for a color well. */
export function toHex6(color: string): string {
    const hex = color.trim().replace(/^#/, "");
    if (/^[0-9a-f]{3,4}$/i.test(hex)) return `#${[...hex.slice(0, 3)].map((digit) => digit + digit).join("")}`.toLowerCase();
    if (/^[0-9a-f]{6}([0-9a-f]{2})?$/i.test(hex)) return `#${hex.slice(0, 6)}`.toLowerCase();
    return "#000000";
}
/** `top` over `under` at `amount`, as #rrggbb. */
export function mix(top: string, under: string, amount: number): string {
    const [a, b] = [channels(top), channels(under)];
    return `#${a.map((value, index) => Math.round(value * amount + b[index] * (1 - amount)).toString(16).padStart(2, "0")).join("")}`;
}

let probe: CanvasRenderingContext2D | null = null;
/** Any CSS color the owner types (a name, rgb(), hsl(), a hex) as #rrggbb, or null when it is not a color. */
export function readColor(text: string): string | null {
    const value = text.trim();
    if (!value) return null;
    if (/^#?([0-9a-f]{3}|[0-9a-f]{6})$/i.test(value)) return toHex6(value);
    probe ??= document.createElement("canvas").getContext("2d");
    if (!probe) return null;
    // The canvas keeps its last fill when it cannot read a color, so two different sentinels tell a refusal apart.
    probe.fillStyle = "#010203";
    probe.fillStyle = value;
    const first = probe.fillStyle;
    probe.fillStyle = "#040506";
    probe.fillStyle = value;
    if (probe.fillStyle !== first) return null;
    if (first.startsWith("#")) return first;
    const parts = first.match(/[\d.]+/g)?.map(Number) ?? [];
    return parts.length >= 3 ? `#${parts.slice(0, 3).map((part) => Math.round(part).toString(16).padStart(2, "0")).join("")}` : null;
}

// Settings reads and writes these by id: theme.preset, theme.split, theme.gap, theme.radius, theme.depth, theme.tabs, theme.line, theme.color.<key>.

/** The value of a theme setting as text, and whether the owner changed it. */
export function themeSetting(id: string, look: ThemeLook): { value: string | boolean; changed: boolean } {
    const { custom } = look;
    if (id === "theme.preset") return { value: look.theme.id, changed: false };
    if (id === "theme.split") return { value: look.split, changed: custom.split !== undefined };
    if (id === "theme.gap") return { value: String(look.gap), changed: custom.gap !== undefined };
    if (id === "theme.radius") return { value: String(look.radius), changed: custom.radius !== undefined };
    if (id === "theme.tabs") return { value: look.shape, changed: custom.shape !== undefined };
    if (id === "theme.tabLine") return { value: look.tabLine, changed: custom.tabLine !== undefined };
    if (id === "theme.tabBar") return { value: String(look.tabBar), changed: custom.tabBar !== undefined };
    if (id === "theme.depth") return { value: String(look.depth), changed: custom.depth !== undefined };
    if (id === "theme.line") return { value: look.line ?? mix(look.colors.text, look.colors.sheet, 0.09), changed: look.line !== undefined };
    const key = id.replace("theme.color.", "") as ColorKey;
    return { value: toHex6(look.colors[key] ?? "#000000"), changed: custom.colors?.[key] !== undefined };
}

/** Sets a theme setting of the theme in front. Undefined, or the theme's own value, gives the theme's own value back. */
export function setThemeSetting(id: string, value: string | undefined) {
    const theme = themes.find((item) => item.id === readTheme()) ?? themes[0];
    if (id === "theme.preset") return value ? setTheme(value) : undefined;
    const own = lookOf(theme);
    const same = (mine: string | number) => value === undefined || value === String(mine);
    if (id === "theme.split") return customize(theme.id, { split: same(own.split) ? undefined : (value as Split) });
    if (id === "theme.gap") return customize(theme.id, { gap: same(own.gap) ? undefined : Number(value) });
    if (id === "theme.radius") return customize(theme.id, { radius: same(own.radius) ? undefined : Number(value) });
    if (id === "theme.tabs") return customize(theme.id, { shape: same(own.shape) ? undefined : (value as Shape) });
    if (id === "theme.tabLine") return customize(theme.id, { tabLine: value === "false" ? false : undefined });
    if (id === "theme.tabBar") return customize(theme.id, { tabBar: same(own.tabBar) ? undefined : Number(value) });
    if (id === "theme.depth") return customize(theme.id, { depth: same(own.depth) ? undefined : Number(value) });
    const color = value === undefined ? null : readColor(value);
    if (value !== undefined && !color) return;
    if (id === "theme.line") return customize(theme.id, { line: color ?? undefined });
    const key = id.replace("theme.color.", "") as ColorKey;
    customize(theme.id, { colors: { [key]: color && color !== toHex6(own.colors[key]) ? color : undefined } });
}

/** Applies the selected palette, with the owner's changes, to portals as well as the dock. */
export function ThemeExplorer({ hidden = false }: { hidden?: boolean }) {
    const look = useThemeLook();
    const { theme } = look;

    useEffect(() => {
        const root = document.documentElement;
        const { window: windowColor, sheet, raised, text, soft, accent } = look.colors;
        const shape = shapes[look.shape];
        const lines = look.split === "line";
        const layers = surfacesOf(look);
        const variables: Record<string, string> = {
            "--theme-window": windowColor,
            "--theme-sheet": sheet,
            "--theme-frame": layers.frame,
            "--theme-work": layers.work,
            "--theme-depth-panel": layers.panel,
            "--theme-depth-card": layers.card,
            "--theme-raised": raised,
            "--theme-menu": raised,
            "--theme-text": text,
            "--theme-soft": soft,
            "--theme-mute": soft,
            "--theme-faint": `color-mix(in srgb, ${soft} 65%, ${windowColor})`,
            "--theme-ink": windowColor,
            "--theme-line": look.line ?? `color-mix(in srgb, ${text} 9%, transparent)`,
            "--theme-tint": `color-mix(in srgb, ${text} 5%, transparent)`,
            "--theme-press": `color-mix(in srgb, ${text} 9%, transparent)`,
            "--theme-accent": accent,
            // Flush panels have square corners: a rounded corner against a line leaves a notch.
            "--theme-panel-radius": lines ? "0px" : `${look.radius}px`,
            "--theme-gap": lines ? "0px" : `${look.gap}px`,
            "--theme-tab-radius": shape.tab,
            "--theme-tab-margin-block": shape.block,
            "--theme-tab-margin-inline": shape.inline,
            "--theme-button-radius": shape.button,
            "--theme-tab-shadow": shape.shadow,
            "--theme-tab-active": shape.active === "surface" ? layers.work : shape.active,
            "--theme-tab-line": look.tabLine ? "var(--theme-line)" : "transparent",
            "--theme-tab-bar": `${look.tabBar}px`,
            "--theme-font-display": faces[theme.display] ?? faces.system,
            "--theme-font-body": faces[theme.ui ?? "system"],
        };
        if (theme.ui) variables["--theme-font-ui"] = faces[theme.ui];
        root.dataset.pitwallTheme = theme.id;
        root.dataset.pitwallSplit = look.split;
        if (theme.sunk) root.dataset.pitwallSunk = "";
        else delete root.dataset.pitwallSunk;
        root.dataset.pitwallShape = look.shape;
        if (shape.active === "surface") root.dataset.pitwallTabFill = "surface";
        else delete root.dataset.pitwallTabFill;
        Object.entries(variables).forEach(([key, value]) => root.style.setProperty(key, value));
        return () => {
            delete root.dataset.pitwallTheme;
            delete root.dataset.pitwallSplit;
            delete root.dataset.pitwallSunk;
            delete root.dataset.pitwallShape;
            delete root.dataset.pitwallTabFill;
            Object.keys(variables).forEach((key) => root.style.removeProperty(key));
        };
    }, [look, theme]);

    // Another window of the same app (the landing page and the app it shows) picked a theme or changed one: follow it.
    useEffect(() => {
        const onStorage = (event: StorageEvent) => {
            if (event.key === STORAGE_KEY && event.newValue) setTheme(event.newValue, false);
            if (event.key === CUSTOM_KEY) {
                customs = null;
                notify();
            }
        };
        window.addEventListener("storage", onStorage);
        return () => window.removeEventListener("storage", onStorage);
    }, []);

    const select = (id: string) => setTheme(id);
    return hidden ? null : <VariantSwitcher feature="pitwall-themes" items={themes.map((item) => ({ ...item, swatches: [item.colors[1], item.colors[2], item.colors[5]] }))} activeId={theme.id} onSelect={select} placement="beside" label="Theme" />;
}
