// Syntax colors with Shiki: VS Code's own TextMate grammars and VS Code theme files, so a token
// gets the color it gets in an editor. Synchronous (JavaScript regex engine), so the editor renders in one pass.

import { createHighlighterCoreSync } from "shiki/core";
import { createJavaScriptRegexEngine } from "shiki/engine/javascript";
import typescript from "@shikijs/langs/typescript";
import json from "@shikijs/langs/json";
import markdown from "@shikijs/langs/markdown";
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

/** Every syntax theme a design can ask for. Dark ones first, then light ones. */
export type Syntax = "dark-modern" | "github-dark-default" | "vesper" | "rose-pine" | "rose-pine-moon" | "tokyo-night" | "poimandres" | "catppuccin-mocha" | "catppuccin-macchiato" | "everforest-dark" | "kanagawa-wave" | "vitesse-dark" | "min-dark" | "night-owl" | "nord" | "one-dark-pro" | "ayu-dark" | "gruvbox-dark-soft" | "houston" | "github-light-default" | "min-light" | "vitesse-light" | "rose-pine-dawn" | "catppuccin-latte" | "everforest-light" | "solarized-light" | "one-light" | "gruvbox-light-soft" | "snazzy-light" | "kanagawa-lotus" | "night-owl-light";
export const syntaxNames: Partial<Record<Syntax, string>> = { "dark-modern": "Dark Modern", "github-dark-default": "GitHub Dark" };
export type ColoredToken = { content: string; color?: string; italic: boolean };

// Dark Modern takes its token rules from Dark+; only the plain text color differs (editor.foreground).
const darkModern = { ...darkPlus, name: "dark-modern", fg: vs["editor.foreground"], bg: vs["editor.background"] };

const highlighter = createHighlighterCoreSync({
    themes: [darkModern, githubDarkDefault, vesper, rosePine, rosePineMoon, tokyoNight, poimandres, catppuccinMocha, catppuccinMacchiato, everforestDark, kanagawaWave, vitesseDark, minDark, nightOwl, nord, oneDarkPro, ayuDark, gruvboxDarkSoft, houston, githubLightDefault, minLight, vitesseLight, rosePineDawn, catppuccinLatte, everforestLight, solarizedLight, oneLight, gruvboxLightSoft, snazzyLight, kanagawaLotus, nightOwlLight],
    langs: [typescript, json, markdown],
    engine: createJavaScriptRegexEngine(),
});

function langOf(path: string): string {
    if (path.endsWith(".json")) return "json";
    if (path.endsWith(".md")) return "markdown";
    return "typescript";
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

/** The plain text color of a syntax theme, for the places around the code. */
export function syntaxForeground(syntax: Syntax): string {
    return highlighter.getTheme(syntax).fg;
}
