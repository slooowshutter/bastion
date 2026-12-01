// The two kinds of model of the Jarvis demo, through OpenRouter: a decision model (Jev and the others of the Decisions
// API) that answers typed choices, and Haiku 5.5 that writes JSON or a spoken line. The key stays in this process:
// OPENROUTER_API_KEY of the shell that runs `npm run dev`. Nothing here reaches the page but the answers.

import type { Option } from "../../jarvis/model";

const DECISIONS = "https://openrouter.ai/api/alpha/decisions";
const CHAT = "https://openrouter.ai/api/v1/chat/completions";
export const HAIKU = "anthropic/claude-haiku-5.5";

/** The decision models the page offers, from the bench of 30 Nov 2026 (docs/TODO.md 107.6). */
export const DECIDERS = ["typesafe/jev-1.14", "liquid/d1.2-ultra", "perplexity/pplx-decider-v1.2"] as const;

export type Answer = { choice: string; confidence: number; top: [string, number][]; options: number };
export type Asked = { answers: Record<string, Answer>; ms: number; cost: number | null };

export function openRouterKey(): string {
    const key = process.env.OPENROUTER_API_KEY;
    if (!key) throw new Error("OPENROUTER_API_KEY is not set in the shell that runs npm run dev");
    return key;
}

/** One call of a decision model: several choices asked together, answered in parallel. */
export async function ask(model: string, state: string, questions: Record<string, { instructions: string; options: Option[] }>): Promise<Asked> {
    const started = performance.now();
    const response = await fetch(DECISIONS, {
        method: "POST",
        headers: { Authorization: `Bearer ${openRouterKey()}`, "Content-Type": "application/json" },
        body: JSON.stringify({
            model,
            state,
            questions: Object.fromEntries(
                Object.entries(questions).map(([name, question]) => [name, { type: "choice", instructions: question.instructions, criteria: Object.fromEntries(question.options.map((option) => [option.key, option.about])) }]),
            ),
        }),
    });
    const text = await response.text();
    if (!response.ok) throw new Error(`${model} answered ${response.status}: ${text.slice(0, 300)}`);
    const data = JSON.parse(text) as { answers?: Record<string, { type?: string; choice?: string; confidence?: number; probabilities?: Record<string, number> }>; usage?: { cost?: number } };
    const answers: Record<string, Answer> = {};
    for (const [name, question] of Object.entries(questions)) {
        const answer = data.answers?.[name];
        if (!answer?.choice) throw new Error(`${model} gave no answer to "${name}": ${text.slice(0, 300)}`);
        const top = Object.entries(answer.probabilities ?? {})
            .sort((a, b) => b[1] - a[1])
            .slice(0, 3);
        answers[name] = { choice: answer.choice, confidence: answer.confidence ?? answer.probabilities?.[answer.choice] ?? 0, top, options: question.options.length };
    }
    return { answers, ms: Math.round(performance.now() - started), cost: data.usage?.cost ?? null };
}

/** One call of Haiku 5.5 with no reasoning. `json` asks for one JSON object and parses it. */
export async function haiku(system: string, user: string, json: boolean, maxTokens: number): Promise<{ text: string; value: unknown; ms: number; cost: number | null }> {
    const started = performance.now();
    const response = await fetch(CHAT, {
        method: "POST",
        headers: { Authorization: `Bearer ${openRouterKey()}`, "Content-Type": "application/json" },
        body: JSON.stringify({
            model: HAIKU,
            messages: [
                { role: "system", content: system },
                { role: "user", content: user },
            ],
            temperature: 0,
            max_tokens: maxTokens,
            reasoning: { effort: "none" },
            ...(json ? { response_format: { type: "json_object" } } : {}),
            provider: { sort: "latency" },
        }),
    });
    const body = await response.text();
    if (!response.ok) throw new Error(`Haiku answered ${response.status}: ${body.slice(0, 300)}`);
    const data = JSON.parse(body) as { choices?: { message?: { content?: string } }[]; usage?: { cost?: number } };
    const text = (data.choices?.[0]?.message?.content ?? "").trim();
    let value: unknown = null;
    if (json) {
        try {
            value = JSON.parse(text.slice(text.indexOf("{"), text.lastIndexOf("}") + 1));
        } catch (error) {
            throw new Error(`Haiku did not answer JSON (${error instanceof Error ? error.message : error}): ${text.slice(0, 200)}`);
        }
    }
    return { text, value, ms: Math.round(performance.now() - started), cost: data.usage?.cost ?? null };
}

export const failure = (error: unknown) => (error instanceof Error ? error.message : String(error));

/**
 * These routes spend the owner's OpenRouter and Azure credit, so they answer only under `npm run jarvis`, which
 * listens on 127.0.0.1 (`npm run dev` listens on every interface). The Host and Origin checks, as in api/grok, stop
 * other pages in the browser and DNS rebinding: they are headers, so they prove nothing on their own.
 */
export function refused(request: Request, post: boolean): Response | null {
    if (process.env.JARVIS !== "on") return Response.json({ error: "The Jarvis routes are off. Start this folder with npm run jarvis, which listens on this Mac only." }, { status: 403 });
    const host = request.headers.get("host") ?? "";
    let local = /^(127\.0\.0\.1|localhost|\[::1\])(:\d+)?$/.test(host);
    if (local && post) {
        try {
            const origin = request.headers.get("origin");
            local = origin !== null && new URL(origin).host === host;
        } catch {
            local = false;
        }
    }
    return local ? null : Response.json({ error: "The Jarvis routes answer only to this Mac's own page." }, { status: 403 });
}
