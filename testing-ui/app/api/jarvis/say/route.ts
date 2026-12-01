// The spoken line of the Jarvis demo: one or two short sentences for the ear (docs/TODO.md 5.8.3), from what the window
// now shows. The detail stays on the screen. Haiku 5.5, the brain of Bastion's own voice agent (part 23).

import { failure, haiku, refused } from "../llm";

export const dynamic = "force-dynamic";

const MAX = 4_000;

const INTENTS = ["show", "question", "request", "chat"];

export async function POST(request: Request) {
    const no = refused(request, true);
    if (no) return no;
    let raw: Record<string, unknown>;
    try {
        raw = (await request.json()) as Record<string, unknown>;
    } catch (error) {
        return Response.json({ error: `The body is not JSON: ${failure(error)}` }, { status: 400 });
    }
    const text = typeof raw.text === "string" ? raw.text.trim().slice(0, 600) : "";
    if (!text) return Response.json({ error: "text is missing" }, { status: 400 });
    const intent = typeof raw.intent === "string" && INTENTS.includes(raw.intent) ? raw.intent : "show";
    const shown = typeof raw.shown === "string" ? raw.shown.slice(0, MAX) : "nothing changed";
    const system =
        `You are the voice of Bastion, an app that runs coding agents, talking to its owner on his Mac like Jarvis. The window already shows what he asked for; you say the short version out loud.\n` +
        `Rules: at most two short sentences, about 25 words. No markdown, no lists, no code, no file paths, no ids. Round numbers. Answer in the language he spoke (English or French).\n` +
        `- show: say what is on screen in a few words and the one thing worth knowing ("Twelve workspaces, four wait on you.").\n` +
        `- question: answer it from what is on screen. If the screen does not hold the answer, say so plainly.\n` +
        `- request: an action on the work (merge, start, send, deploy, save an idea) that this demo cannot do yet: say in one sentence that it will go to Chief when Chief exists.\n` +
        `- chat: answer briefly and warmly.\n` +
        `Only use facts from what is on screen. Never make up a number.`;
    try {
        const said = await haiku(system, `He said: "${text}"\nIntent: ${intent}\nWhat the window shows now:\n${shown}`, false, 120);
        return Response.json({ line: said.text.replace(/\s+/g, " ").trim(), ms: said.ms, cost: said.cost });
    } catch (error) {
        console.error("Jarvis: no spoken line:", failure(error));
        return Response.json({ error: failure(error) }, { status: 502 });
    }
}
