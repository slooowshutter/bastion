// Versions of Vitesse Dark, the code colors of Graphite Dock, that each change exactly one color and keep all the others.
// Vitesse Dark is mostly warm: yellow-tan names (members, today, steps), yellow keys (userId:), and orange-red
// const, function and operators. Each version swaps one of the two big ones; the rest stays yellow and orange.
// A replacement keeps the brightness of the color it replaces (same OKLCH lightness and chroma), only its hue moves.

import vitesseDark from "@shikijs/themes/vitesse-dark";

export type CodeColors = { id: string; name: string; note: string; from: string; to: string };

/** Vitesse Dark's color for names: variables, parameters, members. */
const names = "#bd976a";
/** Vitesse Dark's color for const, function, type, operators and null. */
const keywords = "#cb7676";

export const codeColors = [
    // Yellow names swapped, orange kept.
    { id: "cc-names-sky", name: "Names sky", note: "Names (members, today, steps) in sky blue. const and function stay orange.", from: names, to: "#6AA8C4" },
    { id: "cc-names-blue", name: "Names blue", note: "Names (members, today, steps) in blue. const and function stay orange.", from: names, to: "#76A4CB" },
    { id: "cc-names-periwinkle", name: "Names periwinkle", note: "Names (members, today, steps) in periwinkle. const and function stay orange.", from: names, to: "#8A9DCF" },
    { id: "cc-names-violet", name: "Names violet", note: "Names (members, today, steps) in violet. const and function stay orange.", from: names, to: "#9E97CB" },
    { id: "cc-names-orchid", name: "Names orchid", note: "Names (members, today, steps) in orchid pink. const and function stay orange.", from: names, to: "#B58FBB" },
    { id: "cc-names-ice", name: "Names ice", note: "Names (members, today, steps) in pale ice blue. const and function stay orange.", from: names, to: "#A7CADC" },
    { id: "cc-names-white", name: "Names white", note: "Names (members, today, steps) in the plain text color. const and function stay orange.", from: names, to: "#DBD7CA" },
    { id: "cc-names-grey", name: "Names grey", note: "Names (members, today, steps) in grey. const and function stay orange.", from: names, to: "#999FA6" },
    // Orange const swapped, yellow kept.
    { id: "cc-const-green", name: "const green", note: "const, function and operators in the green of export and return. Names stay yellow.", from: keywords, to: "#4D9375" },
    { id: "cc-const-sky", name: "const sky", note: "const, function and operators in sky blue. Names stay yellow.", from: keywords, to: "#3E9EC7" },
    { id: "cc-const-blue", name: "const blue", note: "const, function and operators in blue. Names stay yellow.", from: keywords, to: "#5C96D1" },
    { id: "cc-const-periwinkle", name: "const periwinkle", note: "const, function and operators in periwinkle. Names stay yellow.", from: keywords, to: "#7B8DD3" },
    { id: "cc-const-violet", name: "const violet", note: "const, function and operators in violet. Names stay yellow.", from: keywords, to: "#9C82CA" },
    { id: "cc-const-magenta", name: "const magenta", note: "const, function and operators in magenta. Names stay yellow.", from: keywords, to: "#B779B1" },
    { id: "cc-const-pink", name: "const pink", note: "const, function and operators in pink. Names stay yellow.", from: keywords, to: "#C47599" },
    { id: "cc-const-grey", name: "const grey", note: "const, function and operators in grey. Names stay yellow.", from: keywords, to: "#8C9399" },
] as const satisfies readonly CodeColors[];

export type CodeColorsId = (typeof codeColors)[number]["id"];

/** Vitesse Dark with one color swapped. */
export function toShikiTheme(scheme: CodeColors) {
    return {
        ...vitesseDark,
        name: scheme.id,
        tokenColors: vitesseDark.tokenColors?.map((rule) => (rule.settings.foreground?.toLowerCase() === scheme.from ? { ...rule, settings: { ...rule.settings, foreground: scheme.to } } : rule)),
    };
}
