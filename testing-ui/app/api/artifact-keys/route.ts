// The engine's half of "an artifact uses a key of the Vault" (docs/TODO.md 109), played by the dev server: the page
// asked through bastion.js, the app checked the owner's yes and the cap (shared/artifact-keys.tsx), and this adds the
// key and calls the key's own host. A key reaches only its host and its paths, so a page cannot send it elsewhere.
// The key stays in this process: OPENROUTER_API_KEY of the shell that runs `npm run dev`.

import { notSameOrigin } from "../same-origin";

export const dynamic = "force-dynamic";

/** For each key of the Vault that a page may use: where the key lives here, its host, and the paths a page may call. */
const KEYS: Record<string, { env: string; origin: string; paths: string[]; models: string[] }> = {
    // ponytail: the demo's three models only; the engine's version takes the owner's cap and any model.
    openrouter: { env: "OPENROUTER_API_KEY", origin: "https://openrouter.ai", paths: ["/api/v1/chat/completions"], models: ["anthropic/claude-haiku-5.5", "openai/gpt-6-luna", "deepseek/deepseek-v4.1-flash"] },
};
/** A page's call cannot ask for more than this, whatever it sends. */
const MAX_TOKENS = 1_000;
const MAX_BODY = 64_000;

export async function POST(request: Request) {
    const refused = notSameOrigin(request);
    if (refused) return Response.json({ error: refused }, { status: 403 });
    let raw: string;
    try {
        raw = await request.text();
    } catch (error) {
        return Response.json({ error: `The body could not be read: ${error instanceof Error ? error.message : error}` }, { status: 400 });
    }
    if (raw.length > MAX_BODY) return Response.json({ error: `The call is larger than ${MAX_BODY} bytes` }, { status: 413 });
    let call: { key?: unknown; path?: unknown; body?: unknown };
    try {
        call = JSON.parse(raw);
    } catch (error) {
        return Response.json({ error: `The body is not JSON: ${error instanceof Error ? error.message : error}` }, { status: 400 });
    }
    const spec = typeof call.key === "string" ? KEYS[call.key] : undefined;
    if (!spec) return Response.json({ error: `No key called "${String(call.key)}" may be used by a page` }, { status: 403 });
    if (typeof call.path !== "string" || !spec.paths.includes(call.path)) return Response.json({ error: `A page may call only ${spec.paths.join(", ")} with ${String(call.key)}` }, { status: 403 });
    if (!call.body || typeof call.body !== "object" || Array.isArray(call.body)) return Response.json({ error: "The call needs a JSON object as its body" }, { status: 400 });
    const model = (call.body as Record<string, unknown>).model;
    if (typeof model !== "string" || !spec.models.includes(model)) return Response.json({ error: `This demo lets a page use only ${spec.models.join(", ")}` }, { status: 403 });
    const secret = process.env[spec.env];
    if (!secret) return Response.json({ error: `${spec.env} is not set in the shell that runs npm run dev` }, { status: 503 });

    // The cap counts dollars, so every answer must say what it cost, in one piece.
    const body = { ...(call.body as Record<string, unknown>), stream: false, usage: { include: true } } as Record<string, unknown>;
    body.max_tokens = Math.min(typeof body.max_tokens === "number" && body.max_tokens > 0 ? body.max_tokens : 400, MAX_TOKENS);
    try {
        const answer = await fetch(spec.origin + call.path, { method: "POST", headers: { Authorization: `Bearer ${secret}`, "Content-Type": "application/json" }, body: JSON.stringify(body) });
        const text = await answer.text();
        let data: unknown;
        try {
            data = JSON.parse(text);
        } catch {
            data = { error: { message: text.slice(0, 300) } };
        }
        return Response.json({ status: answer.status, data }, { status: answer.ok ? 200 : 502 });
    } catch (error) {
        const why = error instanceof Error ? error.message : String(error);
        console.error(`Artifact key ${String(call.key)}: the call failed:`, why);
        return Response.json({ error: why }, { status: 502 });
    }
}
