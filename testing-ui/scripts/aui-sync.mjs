// affectUI items for the Dashboard and the landing page.
//   node scripts/aui-sync.mjs <item> [<item> ...]     for example: node scripts/aui-sync.mjs agent-fleet-clean badge
//   node scripts/aui-sync.mjs                         only writes the theme sheet again
// 1. Copies <item>.tsx, unchanged, from affectUI into components/ui/, with every item it imports.
// 2. Writes app/dashboard/aui-theme.generated.css: every color of every copied item, declared again inside
//    .aui-theme in the colors of the app's theme. <AuiTheme> (app/dashboard/aui-theme.tsx) loads that sheet.
// Never edit a copied file or the generated sheet: fix a color in the hand-written app/dashboard/aui-theme.css.
// To drop an item, delete its file in components/ui/ and run the script with no item.

import { copyFileSync, existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = join(dirname(fileURLToPath(import.meta.url)), "..");
const source = join(homedir(), "conductor/workspaces/affect-ui/castries/src/components/ui");
const target = join(root, "components/ui");
const sheet = join(root, "app/dashboard/aui-theme.generated.css");

// 1. Copy ------------------------------------------------------------------------------------------------------------

const copied = new Set();
function copy(item, askedBy) {
    if (copied.has(item)) return;
    const file = join(source, `${item}.tsx`);
    if (!existsSync(file)) throw new Error(`affectUI has no item "${item}"${askedBy ? `, which ${askedBy} imports` : ""}. Its items are in ${source}`);
    copied.add(item);
    mkdirSync(target, { recursive: true });
    copyFileSync(file, join(target, `${item}.tsx`));
    for (const [, needed] of readFileSync(file, "utf8").matchAll(/["']@\/components\/ui\/([\w-]+)["']/g)) copy(needed, item);
}
for (const item of process.argv.slice(2)) copy(item.replace(/\.tsx$/, ""));
if (copied.size) console.log(`copied into components/ui: ${[...copied].join(", ")}`);

// 2. The theme sheet -------------------------------------------------------------------------------------------------
// An item keeps its colors in variables (--ui-<abbr>-<role>, once for light, once for dark) and in a few rules. Each
// color-carrying declaration is written again under ".aui-theme.aui-theme", which wins over the item's own rules and
// keeps their order, with every color literal swapped for the theme's:
//   a grey            the place it has between affectUI's own dark greys (window, sheet, raised, soft, text), so the
//                     Affect theme gives back affectUI's dark mode and every other theme its own tones
//   white with alpha  the theme's text with that alpha; black with alpha: a shadow in the window's tint
//   a blue or a teal  the theme's accent, or a tint of it (also a violet when the role says accent, link, focus)
//   green, amber, red the dock's status colors
//   near-white on a fill of the accent or of a status color: an ink that can be read on it
// The --at-* variables are set by app/dashboard/aui-theme.css.

const STATUS = { accent: "var(--at-accent)", green: "var(--at-green)", amber: "var(--at-amber)", red: "var(--at-red)" };
/** affectUI's dark greys by lightness (0 to 255), and the theme color that stands at each. */
const GREYS = [[0, "var(--at-shade)"], [12.3, "var(--at-window)"], [20.3, "var(--at-sheet)"], [35, "var(--at-raised)"], [163, "var(--at-soft)"], [237, "var(--at-text)"]];
const COLOR = /#[0-9a-fA-F]{3,8}\b|\b(?:rgb|hsl)a?\([^()]*\)|\b(?:white|black)\b/g;
const PAINTS_TEXT = /^(color|fill|stroke|caret-color|-webkit-text-fill-color)$/;
const mix = (color, percent, into) => (percent >= 100 ? color : `color-mix(in srgb, ${color} ${Math.max(1, Math.round(percent))}%, ${into})`);

function parseColor(token) {
    if (token === "white") return { r: 255, g: 255, b: 255, a: 1 };
    if (token === "black") return { r: 0, g: 0, b: 0, a: 1 };
    if (token[0] === "#") {
        const hex = token.length < 6 ? [...token.slice(1)].map((c) => c + c).join("") : token.slice(1);
        const [r, g, b, a = 255] = hex.match(/../g).map((pair) => parseInt(pair, 16));
        return { r, g, b, a: a / 255 };
    }
    const parts = token.slice(token.indexOf("(") + 1, -1).split(/[\s,/]+/).filter(Boolean);
    if (parts.length < 3 || parts.some((part) => !/^[\d.]+(%|deg)?$/.test(part))) return null;
    const number = (part, whole) => (part.endsWith("%") ? (parseFloat(part) / 100) * whole : parseFloat(part));
    const a = parts[3] ? number(parts[3], 1) : 1;
    if (token.startsWith("rgb")) return { r: number(parts[0], 255), g: number(parts[1], 255), b: number(parts[2], 255), a };
    const [h, s, l] = [parseFloat(parts[0]), number(parts[1], 1), number(parts[2], 1)];
    const channel = (n) => 255 * (l - s * Math.min(l, 1 - l) * Math.max(-1, Math.min((n + h / 30) % 12 - 3, 9 - ((n + h / 30) % 12), 1)));
    return { r: channel(0), g: channel(8), b: channel(4), a };
}

/** One color literal in the theme's colors. `kind` says what it became, `solid` that it is a full accent or status color. */
function themed(token, prop, role) {
    const color = parseColor(token);
    if (!color) return { css: token, kind: null };
    const { r, g, b, a } = color;
    const [max, min] = [Math.max(r, g, b), Math.min(r, g, b)];
    const l = (max + min) / 510;
    const s = max === min ? 0 : (max - min) / (255 - Math.abs(max + min - 255));
    const fade = (css) => mix(css, a * 100, "transparent");
    if (max - min <= 14 || s < 0.22) {
        const grey = (r + g + b) / 3;
        if (grey >= 250 && a < 1) return { css: mix("var(--at-text)", a * 108, "transparent"), kind: "grey", light: a >= 0.6 };
        if (grey >= 237) return { css: fade("var(--at-text)"), kind: "grey", light: a >= 0.6 };
        if (grey <= 8) return { css: fade("var(--at-shade)"), kind: "shade" };
        const at = GREYS.findIndex(([level]) => level > grey);
        const [[low, dark], [high, bright]] = [GREYS[at - 1], GREYS[at]];
        const t = (grey - low) / (high - low);
        // Secondary text sits close to "soft": it takes soft itself, which keeps it readable on a raised card.
        const css = t < 0.06 ? dark : t > 0.94 || (bright === "var(--at-soft)" && t >= 0.75) ? bright : mix(bright, t * 100, dark);
        return { css: fade(css), kind: "grey", light: grey >= 225 && a >= 0.6 };
    }
    const d = max - min;
    const hue = (60 * (max === r ? ((g - b) / d) % 6 : max === g ? (b - r) / d + 2 : (r - g) / d + 4) + 360) % 360;
    const kind =
        hue >= 345 || hue < 18 ? "red" : hue < 70 ? "amber" : hue < 165 ? "green" : hue < 250 ? "accent"
        : /blue|accent|link|focus|info|select|primary/.test(role) ? "accent"
        : /green|ok|good|success|done|pass|online|add/.test(role) ? "green"
        : /amber|warn|wait|needs|orange|yellow/.test(role) ? "amber"
        : /red|danger|fail|bad|error|del/.test(role) ? "red"
        : null;
    if (!kind) return { css: token, kind: null };
    const base = STATUS[kind];
    if (a < 1) return { css: fade(base), kind };
    if (l >= 0.92 && !PAINTS_TEXT.test(prop)) return { css: mix(base, 16, "transparent"), kind };
    if (l >= 0.8) return { css: mix(base, 80 - ((Math.min(l, 0.95) - 0.8) / 0.15) * 45, "var(--at-text)"), kind };
    if (l >= 0.5 || (s >= 0.6 && l >= 0.25)) return { css: base, kind, solid: true };
    return { css: mix(base, Math.min(90, Math.max(8, ((l - 0.08) / 0.57) * 100)), "var(--at-sheet)"), kind };
}

/** Splits at `separator`, outside brackets and quotes. */
function split(text, separator) {
    const parts = [];
    let [depth, quote, from] = [0, "", 0];
    for (let i = 0; i < text.length; i++) {
        const c = text[i];
        if (quote) quote = c === quote ? "" : quote;
        else if (c === '"' || c === "'") quote = c;
        else if (c === "(" || c === "[") depth++;
        else if (c === ")" || c === "]") depth--;
        else if (c === separator && depth === 0) {
            parts.push(text.slice(from, i));
            from = i + 1;
        }
    }
    return [...parts, text.slice(from)].map((part) => part.trim()).filter(Boolean);
}

/** The rules of a sheet, flat, each with the @media or @container around it. */
function rules(css, around = "") {
    const found = [];
    let [depth, from, prelude] = [0, 0, ""];
    for (let i = 0; i < css.length; i++) {
        if (css[i] === "{" && depth++ === 0) [prelude, from] = [css.slice(from, i).trim(), i + 1];
        else if (css[i] === "}" && --depth === 0) {
            const body = css.slice(from, i);
            from = i + 1;
            if (prelude.includes("${")) continue;
            if (/^@(media|container|supports|layer)/.test(prelude)) found.push(...rules(body, `${around}${prelude}{`));
            else if (!prelude.startsWith("@")) found.push({ around, selectors: split(prelude, ","), decls: split(body, ";").map((decl) => [decl.slice(0, decl.indexOf(":")).trim(), decl.slice(decl.indexOf(":") + 1).trim()]) });
        } else if (css[i] === ";" && depth === 0) from = i + 1;
    }
    return found;
}

/** Declarations that fight in the cascade: when one of a family is written again, all of that family are. */
const family = (prop) =>
    prop.startsWith("--") ? prop
    : /^background/.test(prop) ? "background"
    : /^border/.test(prop) && !/radius|collapse|spacing|image/.test(prop) ? "border"
    : /^outline/.test(prop) ? "outline"
    : /^text-decoration/.test(prop) ? "text-decoration"
    : /^(color|box-shadow|text-shadow|fill|stroke|caret-color|-webkit-text-fill-color|accent-color|filter|backdrop-filter|scrollbar-color|stop-color|font-family|text-transform|letter-spacing)$/.test(prop) ? prop
    : null;

const DARK = /^:where\(\.dark,\s*\[data-theme="dark"\]\)\s*/;
const bare = (selector) => selector.replace(DARK, "").replace(/:(hover|active|focus-visible|focus-within|focus)\b/g, "").trim();
const inside = (selector, key) => {
    const at = selector.indexOf(key);
    return at >= 0 && !/[\w-]/.test(selector[at + key.length] ?? "");
};

function themeItem(file) {
    const text = readFileSync(join(target, file), "utf8");
    const css = [...text.matchAll(/\/\* css \*\/\s*`((?:[^`\\]|\\[\s\S])*)`/g)].map((match) => match[1].replace(/\\([\\`])/g, "$1")).join("\n").replace(/\/\*[\s\S]*?\*\//g, "");
    const all = rules(css);

    // What each variable ends as (the dark value comes last), and which elements are filled with an accent or a status color.
    const kinds = new Map();
    const fills = [];
    const kindOf = (prop, value) => {
        const literal = value.replace(/var\(--aui-[\w-]+,\s*([^()]*(?:\([^()]*\)[^()]*)*)\)/g, "$1").match(COLOR)?.[0];
        if (literal) return themed(literal, prop, prop);
        return kinds.get(value.match(/var\((--ui-[\w-]+)/)?.[1]) ?? { kind: null };
    };
    for (const rule of all) for (const [prop, value] of rule.decls) if (prop.startsWith("--")) kinds.set(prop, kindOf(prop, value));
    for (const rule of all)
        for (const [prop, value] of rule.decls) {
            const fill = /^(background(-color)?|fill)$/.test(prop) && !value.includes("gradient") ? kindOf(prop, value) : null;
            if (!fill?.solid) continue;
            for (const selector of rule.selectors) {
                const key = bare(selector);
                // A filled shape of an SVG (".ui-x__ok circle") fills the whole mark (".ui-x__ok"): its check is drawn on it.
                const mark = key.replace(/\s+(circle|rect|ellipse|path)$/, "");
                fills.push({ key, kind: fill.kind }, ...(mark !== key && /__[\w-]+[^\s]*$/.test(mark) ? [{ key: mark, kind: fill.kind }] : []));
            }
        }
    const fillBehind = (selectors) => fills.find((fill) => selectors.some((selector) => inside(bare(selector), fill.key)))?.kind;

    const out = [];
    const dirty = new Set();
    for (const rule of all) {
        const decls = [];
        for (const [prop, value] of rule.decls) {
            const group = family(prop);
            if (!group || value.includes("${")) continue;
            // Text on a fill: the variable "on-<name>" follows <name>, a near-white in a rule follows the fill behind it.
            const named = prop.startsWith("--") && prop.includes("-on-") ? kinds.get(prop.replace("-on-", "-")) : null;
            const behind = named?.solid ? named.kind : PAINTS_TEXT.test(prop) ? fillBehind(rule.selectors) : null;
            // A shared variable with a color as its fallback gives way to that color, themed for this role.
            let next = value.replace(/var\(--aui-[\w-]+,\s*([^()]*(?:\([^()]*\)[^()]*)*)\)/g, (whole, fallback) => (fallback.search(COLOR) >= 0 ? fallback : whole));
            next = next.replace(COLOR, (token) => {
                const color = themed(token, prop, prop.startsWith("--") ? prop : "");
                return behind && color.light ? (behind === "accent" ? "var(--at-on-accent)" : "var(--at-on-status)") : color.css;
            });
            // The face is the app's: the item inherits it instead of asking for Inter. And no label in capitals (BRIEF.md).
            if (prop === "font-family" && value.includes("--aui-font,")) next = "inherit";
            if (prop === "text-transform" && value === "uppercase") next = "none";
            if (prop === "letter-spacing" && rule.decls.some(([name, set]) => name === "text-transform" && set === "uppercase")) next = "0";
            if (next !== value) dirty.add(group);
            decls.push([prop, next, group]);
        }
        if (decls.length) out.push({ around: rule.around, selector: rule.selectors.map((selector) => `.aui-theme.aui-theme ${selector.replace(DARK, "")}`).join(",\n"), decls });
    }
    // Only the families that changed, and of two rules with one selector, the later declaration.
    const last = new Map();
    for (const rule of out) {
        rule.decls = rule.decls.filter(([, , group]) => dirty.has(group));
        for (const decl of rule.decls) {
            const key = `${rule.around}|${rule.selector}|${decl[0]}`;
            const earlier = last.get(key);
            if (earlier && !earlier.decl[1].includes("!important")) earlier.rule.decls = earlier.rule.decls.filter((item) => item !== earlier.decl);
            last.set(key, { rule, decl });
        }
    }
    const written = out.filter((rule) => rule.decls.length).map((rule) => `${rule.around}${rule.selector} {\n${rule.decls.map(([prop, value]) => `    ${prop}: ${value};`).join("\n")}\n}${"}".repeat(rule.around.split("{").length - 1)}`);
    return written.length ? `/* ${file} */\n${written.join("\n")}\n` : "";
}

const items = existsSync(target) ? readdirSync(target).filter((file) => file.endsWith(".tsx")).sort() : [];
const parts = items.map(themeItem).filter(Boolean);
writeFileSync(sheet, `/* Written by scripts/aui-sync.mjs from the ${items.length} items of components/ui. Do not edit: fix a color in aui-theme.css. */\n\n${parts.join("\n")}`);
console.log(`themed ${parts.length} of ${items.length} items: app/dashboard/aui-theme.generated.css`);
