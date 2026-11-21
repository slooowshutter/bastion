/** The files of one project (one workspace's branch), by path. */
export type Files = Record<string, string>;

export type TokenKind = "kw" | "str" | "num" | "com" | "type" | "fn" | "prop" | "punct" | "id" | "plain";
export type CodeLink = { path: string; line: number };
export type Token = { text: string; kind: TokenKind; link?: CodeLink };

const keywords = new Set([
    "import", "from", "export", "type", "function", "const", "let", "return", "if", "else", "for", "of", "new",
    "async", "await", "throw", "try", "catch", "class", "extends", "constructor", "readonly", "as", "null", "true",
    "false", "undefined", "instanceof", "break", "while", "this", "super", "default",
]);
const builtinTypes = new Set(["string", "number", "boolean", "void", "unknown", "never", "any"]);

function resolveImport(files: Files, fromPath: string, spec: string): string | null {
    let bases: string[];
    if (spec.startsWith("@/")) {
        // "@/" is web/ in FitFight and src/ in the other repos.
        bases = [`web/${spec.slice(2)}`, `src/${spec.slice(2)}`];
    } else if (spec.startsWith(".")) {
        const parts = fromPath.split("/").slice(0, -1);
        for (const piece of spec.split("/")) {
            if (piece === "..") parts.pop();
            else if (piece !== ".") parts.push(piece);
        }
        bases = [parts.join("/")];
    } else {
        return null;
    }
    for (const base of bases) {
        for (const candidate of [base, `${base}.ts`, `${base}.tsx`, `${base}/index.ts`]) {
            if (candidate in files) return candidate;
        }
    }
    return null;
}

type Index = { definitions: Map<string, CodeLink>; tokens: Map<string, Token[][]> };
const indexes = new WeakMap<Files, Index>();

/** name -> where it is declared, per project. Only top-level declarations, like a real "go to definition". */
function indexOf(files: Files): Index {
    const cached = indexes.get(files);
    if (cached) return cached;
    const definitions = new Map<string, CodeLink>();
    for (const [path, content] of Object.entries(files)) {
        if (!/\.tsx?$/.test(path)) continue;
        content.split("\n").forEach((text, index) => {
            const match = text.match(/^(?:export\s+)?(?:async\s+)?(?:function|type|const|class|let)\s+([A-Za-z_$][\w$]*)/);
            if (match && !definitions.has(match[1])) definitions.set(match[1], { path, line: index + 1 });
        });
    }
    const index = { definitions, tokens: new Map<string, Token[][]>() };
    indexes.set(files, index);
    return index;
}

export function definitionOf(files: Files, name: string): CodeLink | undefined {
    return indexOf(files).definitions.get(name);
}

const tokenPattern =
    /(\/\/.*$)|("(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*'|`(?:[^`\\]|\\.)*`)|(\b\d[\d_.]*\b)|([A-Za-z_$][\w$]*)|(\s+)|([^\sA-Za-z_$\d"'`]+)/g;

function tokenizeTs(files: Files, path: string, text: string, lineNumber: number): Token[] {
    const { definitions } = indexOf(files);
    const tokens: Token[] = [];
    const importSpec = text.match(/from\s+"([^"]+)"/)?.[1];
    let match: RegExpExecArray | null;
    tokenPattern.lastIndex = 0;
    while ((match = tokenPattern.exec(text))) {
        const [whole, comment, str, num, ident, space] = match;
        if (comment) tokens.push({ text: whole, kind: "com" });
        else if (str) {
            const target = importSpec && str.slice(1, -1) === importSpec ? resolveImport(files, path, importSpec) : null;
            tokens.push({ text: whole, kind: "str", link: target ? { path: target, line: 1 } : undefined });
        } else if (num) tokens.push({ text: whole, kind: "num" });
        else if (ident) {
            const before = text.slice(0, match.index);
            const after = text.slice(match.index + whole.length);
            let kind: TokenKind = "id";
            if (keywords.has(whole)) kind = "kw";
            else if (builtinTypes.has(whole) || /^[A-Z]/.test(whole)) kind = "type";
            else if (/^\s*\(/.test(after) || /^\s*=\s*apiRoute/.test(after)) kind = "fn";
            else if (/\.\s*$/.test(before)) kind = "prop";
            const def = kind !== "kw" && kind !== "prop" ? definitions.get(whole) : undefined;
            const isDeclaration = def && def.path === path && def.line === lineNumber;
            tokens.push({ text: whole, kind, link: def && !isDeclaration ? def : undefined });
        } else if (space) tokens.push({ text: whole, kind: "plain" });
        else tokens.push({ text: whole, kind: "punct" });
    }
    return tokens;
}

function tokenizeJson(text: string): Token[] {
    const tokens: Token[] = [];
    const pattern = /("(?:[^"\\]|\\.)*")(\s*:)?|(\b\d+\b|\btrue\b|\bfalse\b|\bnull\b)|(\s+)|([^\s"]+)/g;
    let match: RegExpExecArray | null;
    while ((match = pattern.exec(text))) {
        const [whole, str, colon, literal, space] = match;
        if (str) {
            tokens.push({ text: str, kind: colon ? "prop" : "str" });
            if (colon) tokens.push({ text: colon, kind: "punct" });
        } else if (literal) tokens.push({ text: whole, kind: "num" });
        else if (space) tokens.push({ text: whole, kind: "plain" });
        else tokens.push({ text: whole, kind: "punct" });
    }
    return tokens;
}

function tokenizeMarkdown(text: string): Token[] {
    if (/^#/.test(text)) return [{ text, kind: "kw" }];
    if (/^\s*-\s/.test(text)) {
        const [, bullet, rest] = text.match(/^(\s*-\s)(.*)$/) ?? ["", "", text];
        return [{ text: bullet, kind: "punct" }, { text: rest, kind: "id" }];
    }
    return [{ text, kind: "id" }];
}

/** Every line of a file as tokens. Identifiers and import paths carry a link for cmd-click. */
export function fileTokens(files: Files, path: string): Token[][] {
    const cache = indexOf(files).tokens;
    const cached = cache.get(path);
    if (cached) return cached;
    const lines = (files[path] ?? "").replace(/\n$/, "").split("\n");
    const result = lines.map((text, index) => {
        if (path.endsWith(".json")) return tokenizeJson(text);
        if (path.endsWith(".md")) return tokenizeMarkdown(text);
        // Links (cmd-click) only in TypeScript; other languages are colored by Shiki alone.
        if (/\.tsx?$/.test(path)) return tokenizeTs(files, path, text, index + 1);
        return [{ text, kind: "plain" as const }];
    });
    cache.set(path, result);
    return result;
}

export function languageOf(path: string): string {
    if (path.endsWith(".ts") || path.endsWith(".tsx")) return "TypeScript";
    if (path.endsWith(".json")) return "JSON";
    if (path.endsWith(".md")) return "Markdown";
    return "Plain Text";
}

export type SearchMatch = { line: number; text: string; ranges: [number, number][] };
export type SearchFileResult = { path: string; matches: SearchMatch[] };

/** Project-wide, case-insensitive text search, like VS Code's cmd-shift-F. */
export function searchProject(files: Files, query: string): SearchFileResult[] {
    const needle = query.trim().toLowerCase();
    if (needle.length < 2) return [];
    const results: SearchFileResult[] = [];
    for (const [path, content] of Object.entries(files)) {
        const matches: SearchMatch[] = [];
        content.split("\n").forEach((text, index) => {
            const lower = text.toLowerCase();
            const ranges: [number, number][] = [];
            let from = lower.indexOf(needle);
            while (from !== -1) {
                ranges.push([from, from + needle.length]);
                from = lower.indexOf(needle, from + needle.length);
            }
            if (ranges.length) matches.push({ line: index + 1, text, ranges });
        });
        if (matches.length) results.push({ path, matches });
    }
    return results;
}
