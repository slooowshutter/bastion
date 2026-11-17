// Syntax colors with Shiki: VS Code's own TextMate grammars and VS Code theme files, so a token
// gets the color it gets in an editor. Synchronous (JavaScript regex engine), so the editor renders in one pass.

import { createHighlighterCoreSync, type GrammarState } from "shiki/core";
import { createJavaScriptRegexEngine } from "shiki/engine/javascript";
import typescript from "@shikijs/langs/typescript";
import json from "@shikijs/langs/json";
import markdown from "@shikijs/langs/markdown";
import tsx from "@shikijs/langs/tsx";
import rust from "@shikijs/langs/rust";
import swift from "@shikijs/langs/swift";
import toml from "@shikijs/langs/toml";
import sql from "@shikijs/langs/sql";
import proto from "@shikijs/langs/proto";
import python from "@shikijs/langs/python";
import dotenv from "@shikijs/langs/dotenv";
import { isEnvFile } from "./env-file";
import shellscript from "@shikijs/langs/shellscript";
import yaml from "@shikijs/langs/yaml";
import css from "@shikijs/langs/css";
import darkPlus from "@shikijs/themes/dark-plus";
import githubDarkDefault from "@shikijs/themes/github-dark-default";
import vesper from "@shikijs/themes/vesper";
import rosePine from "@shikijs/themes/rose-pine";
import rosePineMoon from "@shikijs/themes/rose-pine-moon";
import tokyoNight from "@shikijs/themes/tokyo-night";
import poimandres from "@shikijs/themes/poimandres";
import catppuccinMocha from "@shikijs/themes/catppuccin-mocha";
import catppuccinMacchiato from "@shikijs/themes/catppuccin-macchiato";
import everforestDark from "@shikijs/themes/everforest-dark";
import kanagawaWave from "@shikijs/themes/kanagawa-wave";
import vitesseDark from "@shikijs/themes/vitesse-dark";
import minDark from "@shikijs/themes/min-dark";
import nightOwl from "@shikijs/themes/night-owl";
import nord from "@shikijs/themes/nord";
import oneDarkPro from "@shikijs/themes/one-dark-pro";
import ayuDark from "@shikijs/themes/ayu-dark";
import gruvboxDarkSoft from "@shikijs/themes/gruvbox-dark-soft";
import houston from "@shikijs/themes/houston";
import githubLightDefault from "@shikijs/themes/github-light-default";
import minLight from "@shikijs/themes/min-light";
import vitesseLight from "@shikijs/themes/vitesse-light";
import rosePineDawn from "@shikijs/themes/rose-pine-dawn";
import catppuccinLatte from "@shikijs/themes/catppuccin-latte";
import everforestLight from "@shikijs/themes/everforest-light";
import solarizedLight from "@shikijs/themes/solarized-light";
import oneLight from "@shikijs/themes/one-light";
import gruvboxLightSoft from "@shikijs/themes/gruvbox-light-soft";
import snazzyLight from "@shikijs/themes/snazzy-light";
import kanagawaLotus from "@shikijs/themes/kanagawa-lotus";
import nightOwlLight from "@shikijs/themes/night-owl-light";
import { vs } from "../theme";
import { codeColors, toShikiTheme, type CodeColorsId } from "./code-colors";

/** Every syntax theme a design can ask for. Dark ones first, then light ones. */
export type Syntax = CodeColorsId | "dark-modern" | "github-dark-default" | "vesper" | "rose-pine" | "rose-pine-moon" | "tokyo-night" | "poimandres" | "catppuccin-mocha" | "catppuccin-macchiato" | "everforest-dark" | "kanagawa-wave" | "vitesse-dark" | "min-dark" | "night-owl" | "nord" | "one-dark-pro" | "ayu-dark" | "gruvbox-dark-soft" | "houston" | "github-light-default" | "min-light" | "vitesse-light" | "rose-pine-dawn" | "catppuccin-latte" | "everforest-light" | "solarized-light" | "one-light" | "gruvbox-light-soft" | "snazzy-light" | "kanagawa-lotus" | "night-owl-light";
export const syntaxNames: Partial<Record<Syntax, string>> = { "dark-modern": "Dark Modern", "github-dark-default": "GitHub Dark" };
export type ColoredToken = { content: string; color?: string; italic: boolean };

// Dark Modern takes its token rules from Dark+; only the plain text color differs (editor.foreground).
const darkModern = { ...darkPlus, name: "dark-modern", fg: vs["editor.foreground"], bg: vs["editor.background"] };

const highlighter = createHighlighterCoreSync({
    themes: [...codeColors.map((scheme) => toShikiTheme(scheme)), darkModern, githubDarkDefault, vesper, rosePine, rosePineMoon, tokyoNight, poimandres, catppuccinMocha, catppuccinMacchiato, everforestDark, kanagawaWave, vitesseDark, minDark, nightOwl, nord, oneDarkPro, ayuDark, gruvboxDarkSoft, houston, githubLightDefault, minLight, vitesseLight, rosePineDawn, catppuccinLatte, everforestLight, solarizedLight, oneLight, gruvboxLightSoft, snazzyLight, kanagawaLotus, nightOwlLight],
    langs: [typescript, json, markdown, tsx, rust, swift, toml, sql, proto, python, shellscript, yaml, css, dotenv],
    engine: createJavaScriptRegexEngine(),
});

const langs: Record<string, string> = { json: "json", md: "markdown", ts: "typescript", tsx: "tsx", rs: "rust", swift: "swift", toml: "toml", lock: "toml", sql: "sql", proto: "proto", py: "python", sh: "shellscript", yml: "yaml", yaml: "yaml", css: "css" };

/** The grammar of a file, by its extension. Anything else (text, keys, binary) stays plain. */
function langOf(path: string): string {
    if (isEnvFile(path)) return "dotenv";
    return langs[path.split(".").pop() ?? ""] ?? "text";
}

const cache = new Map<string, ColoredToken[][]>();

/** Every line of `code` as colored tokens. Cached by syntax, language and text. */
export function highlight(code: string, path: string, syntax: Syntax): ColoredToken[][] {
    const lang = langOf(path);
    const key = `${syntax}\u0000${lang}\u0000${code}`;
    const cached = cache.get(key);
    if (cached) return cached;
    const lines = highlighter.codeToTokensBase(code, { lang, theme: syntax }).map((line) =>
        line.map((token) => ({ content: token.content, color: token.color, italic: ((token.fontStyle ?? 0) & 1) === 1 })),
    );
    cache.set(key, lines);
    return lines;
}

/** A file colored so far: `lines` grows by `colorMore`, each chunk going on from the grammar state the last one left. */
export type Coloring = { lines: ColoredToken[][]; source: string[]; lang: string; syntax: Syntax; state?: GrammarState };

const CHUNK = 1000;
const colorings = new Map<string, Coloring>();

/**
 * The colored lines of a whole file, for the editor. The first 1,000 lines are colored at once, so a file of usual size
 * shows colored on its first paint; `colorMore` colors the next 1,000. A 20,000-line file, whole, holds the page for 1.5 s.
 */
export function coloringOf(code: string, path: string, syntax: Syntax): Coloring {
    const lang = langOf(path);
    const key = `${syntax}\u0000${lang}\u0000${code}`;
    let coloring = colorings.get(key);
    if (!coloring) {
        coloring = { lines: [], source: code.split("\n"), lang, syntax };
        colorings.set(key, coloring);
        colorMore(coloring);
    }
    return coloring;
}

export function colorMore(coloring: Coloring): void {
    const from = coloring.lines.length;
    if (from >= coloring.source.length) return;
    const chunk = coloring.source.slice(from, from + CHUNK).join("\n");
    const result = highlighter.codeToTokens(chunk, { lang: coloring.lang, theme: coloring.syntax, grammarState: coloring.state });
    coloring.lines.push(...result.tokens.map((line) => line.map((token) => ({ content: token.content, color: token.color, italic: ((token.fontStyle ?? 0) & 1) === 1 }))));
    coloring.state = result.grammarState;
}

/** The plain text color of a syntax theme, for the places around the code. */
export function syntaxForeground(syntax: Syntax): string {
    return highlighter.getTheme(syntax).fg;
}

// Colors of code the owner picks (Settings, Theme) ------------------------------------------------------------
// Each kind of token is a set of TextMate scopes. A custom version of a syntax theme recolors every rule of that
// theme whose scope belongs to a kind, so the more precise rules of the theme (a key, a constant) keep their kind.

export type TokenRole = "text" | "variables" | "properties" | "functions" | "keywords" | "operators" | "types" | "strings" | "numbers" | "comments";
export type TokenColors = Partial<Record<TokenRole, string>>;

export const tokenRoles: { role: TokenRole; label: string; example: string; scopes: string[] }[] = [
    { role: "text", label: "Plain text", example: "Anything no other color takes", scopes: [] },
    { role: "variables", label: "Variables", example: "value, members, today", scopes: ["variable", "entity.name.variable", "meta.definition.variable", "support.variable"] },
    { role: "properties", label: "Properties and keys", example: "rank:, .length", scopes: ["variable.other.property", "variable.other.object.property", "support.variable.property", "meta.object-literal.key", "meta.property-name", "support.type.property-name", "entity.name.tag.yaml", "entity.other.attribute-name"] },
    { role: "functions", label: "Functions", example: "competitionRank, filter", scopes: ["entity.name.function", "support.function", "variable.function", "meta.function-call.generic"] },
    { role: "keywords", label: "Keywords", example: "export, const, return", scopes: ["keyword", "storage", "variable.language", "keyword.operator.new", "keyword.operator.expression", "keyword.operator.logical.python"] },
    { role: "operators", label: "Operators and brackets", example: "=> > + { }", scopes: ["keyword.operator", "punctuation", "meta.brace", "storage.type.function.arrow"] },
    { role: "types", label: "Types", example: "number, ScoreMemberResult", scopes: ["entity.name.type", "entity.name.class", "entity.other.inherited-class", "support.type", "support.class", "storage.type.primitive", "storage.type.built-in"] },
    { role: "strings", label: "Strings", example: '"tie"', scopes: ["string", "punctuation.definition.string"] },
    { role: "numbers", label: "Numbers and constants", example: "1, true, null", scopes: ["constant", "support.constant"] },
    { role: "comments", label: "Comments", example: "// Ties share a place", scopes: ["comment", "punctuation.definition.comment"] },
];

/** The kind a scope selector colors: the kind of its last scope, by the longest matching prefix. */
function roleOf(selector: string): TokenRole | null {
    const scope = selector.trim().split(/\s+/).pop() ?? "";
    let best: { role: TokenRole; length: number } | null = null;
    for (const { role, scopes } of tokenRoles)
        for (const prefix of scopes) if ((scope === prefix || scope.startsWith(`${prefix}.`)) && prefix.length > (best?.length ?? -1)) best = { role, length: prefix.length };
    return best?.role ?? null;
}

/** A few lines with one of each kind of token, for the defaults and the preview in Settings. */
export const tokenSample = `// Ties share a place: 1, 1, 3.
export function competitionRank(value: number, values: number[]) {
    const above = values.filter((other) => other > value);
    return { rank: above.length + 1, tied: true, label: "tie" };
}`;

const defaultsCache = new Map<string, Record<TokenRole, string>>();

/** The color each kind of token has in a syntax theme, read from the sample as the theme colors it. */
export function tokenDefaults(syntax: Syntax): Record<TokenRole, string> {
    const cached = defaultsCache.get(syntax);
    if (cached) return cached;
    const found = { text: highlighter.getTheme(syntax).fg } as Record<TokenRole, string>;
    for (const line of highlighter.codeToTokensBase(tokenSample, { lang: "typescript", theme: syntax, includeExplanation: true }))
        for (const token of line) {
            const scopes = token.explanation?.[0]?.scopes ?? [];
            const role = scopes.map((scope) => roleOf(scope.scopeName)).findLast((item) => item !== null);
            if (role && token.color && !found[role]) found[role] = token.color;
        }
    for (const { role } of tokenRoles) found[role] ??= found.text;
    defaultsCache.set(syntax, found);
    return found;
}

type Rule = { scope?: string | string[]; settings: { foreground?: string; fontStyle?: string; background?: string } };

/** The syntax theme with the owner's colors. Without any, the theme itself; otherwise a theme made once and named for its colors. */
export function customSyntax(syntax: Syntax, colors: TokenColors): Syntax {
    const picked = tokenRoles.filter(({ role }) => colors[role]).map(({ role }) => `${role}=${colors[role]}`);
    if (!picked.length) return syntax;
    const name = `${syntax}~${picked.join(",")}`;
    if (highlighter.getLoadedThemes().includes(name)) return name as Syntax;
    const base = highlighter.getTheme(syntax);
    const rules: Rule[] = [];
    for (const rule of base.settings as Rule[]) {
        if (!rule.scope) {
            rules.push(rule);
            continue;
        }
        // One rule can name scopes of several kinds: the scopes of a recolored kind leave it for a rule of their own.
        const keep: string[] = [];
        const moved = new Map<string, string[]>();
        for (const scope of Array.isArray(rule.scope) ? rule.scope : rule.scope.split(",")) {
            const role = roleOf(scope);
            const color = role ? colors[role] : undefined;
            if (color) moved.set(color, [...(moved.get(color) ?? []), scope.trim()]);
            else keep.push(scope.trim());
        }
        if (keep.length) rules.push({ ...rule, scope: keep });
        moved.forEach((scopes, color) => rules.push({ ...rule, scope: scopes, settings: { ...rule.settings, foreground: color } }));
    }
    // Each recolored kind also gets a rule of its own: it reaches the tokens the theme colors through a broader rule
    // (a property colored as a variable) or leaves to the plain color, and a more precise rule of the theme still wins.
    for (const { role, scopes } of tokenRoles) if (colors[role] && scopes.length) rules.push({ scope: scopes, settings: { foreground: colors[role] } });
    highlighter.loadThemeSync({ ...base, name, fg: colors.text ?? base.fg, settings: rules, tokenColors: rules });
    return name as Syntax;
}
