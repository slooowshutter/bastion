#!/usr/bin/env node
// Grok Bot as an MCP server, for any agent: Claude Code, Codex, OpenCode, Chief.
// It talks to the bridge of /grok (`npm run grok` must be running), so the map lives in one place.
// The rules of TODO 6 and 29 hold: what an agent sends starts with the agent tag, and an agent
// never clicks a control that logs out, installs, deletes or hides the window.
// ponytail: MCP over stdio by hand (newline JSON-RPC, four methods), no SDK. Add the SDK if we need resources or streaming.
//   claude mcp add grok-bot -- node /path/to/testing-ui/grok-mcp.mjs

import { createInterface } from "node:readline";

const BRIDGE = process.env.GROK_BRIDGE_URL ?? "http://127.0.0.1:4319";
const TAG = "@Marc's agent";

async function read() {
    const res = await fetch(`${BRIDGE}/api/grok`).catch(() => null);
    if (!res) throw new Error(`The Grok Bot bridge does not answer at ${BRIDGE}. Start it with: npm run grok (in testing-ui).`);
    const g = await res.json();
    if (["WINDOW_NOT_FOUND", "ACTION_NOT_SUPPORTED"].includes(g.code))
        throw new Error("Grok Bot's window cannot be read: it is on another desktop or full-screen space, or the Mac is locked. Ask the owner to show Grok Bot.");
    if (!g.ok) throw new Error(`${g.code}: ${g.message}`);
    return g;
}

async function act(op, target, text) {
    const res = await fetch(`${BRIDGE}/api/grok`, {
        method: "POST",
        headers: { "content-type": "application/json", origin: BRIDGE },
        body: JSON.stringify({ op, ref: target?.ref, role: target?.role, name: target?.name, text }),
    });
    const r = await res.json();
    if (!r.ok) throw new Error(`${r.code}: ${r.message}`);
    return r;
}

const allBots = (g) => [...g.pinned, ...g.sections.flatMap((s) => s.bots)];
const runText = (runs) => runs.map((r) => (r.kind === "code" ? `\`${r.text}\`` : r.kind === "strong" ? `**${r.text}**` : r.text)).join("");
const entryText = (e) =>
    e.kind === "day"
        ? `--- ${e.text} ---`
        : e.kind === "event"
          ? `(${e.time}) ${e.text}`
          : `${e.author} (${e.time}):\n${e.blocks.map((b) => (b.kind === "p" ? runText(b.runs) : b.kind === "card" ? `[${b.lines.join(", ")}]` : b.items.map((i) => `- ${runText(i)}`).join("\n"))).join("\n\n")}`;

async function open(name) {
    let g = await read();
    if (g.open.name === name) return g;
    const bot = allBots(g).find((b) => b.label.toLowerCase() === name.toLowerCase());
    if (!bot) throw new Error(`No bot named "${name}". Bots: ${allBots(g).map((b) => b.label).join(", ")}`);
    await act("click", bot);
    for (let i = 0; i < 20; i++) {
        g = await read();
        if (g.open.name === bot.label) return g;
    }
    throw new Error(`Clicked "${bot.label}" but Grok Bot still shows "${g.open.name}".`);
}

const tools = {
    grok_bots: {
        description: "List Grok Bot's bots, which one is open, and which have unread activity.",
        inputSchema: { type: "object", properties: {} },
        run: async () => {
            const g = await read();
            return allBots(g)
                .map((b) => `${b.open ? "* " : "  "}${b.label}${b.unread ? " (unread)" : ""}${b.preview ? `: ${b.preview.slice(0, 100)}` : ""}`)
                .join("\n");
        },
    },
    grok_read: {
        description: "Read the conversation of one bot (opens it in Grok Bot first): every entry read so far, about 10 more for each `older` page.",
        inputSchema: {
            type: "object",
            properties: {
                bot: { type: "string", description: "Bot name, for example Big Bro. Leave out to read the open one." },
                older: { type: "number", description: "How many times to scroll up in Grok Bot first, to load older messages. Each time adds about 10 entries." },
            },
        },
        run: async ({ bot, older = 0 }) => {
            let g = bot ? await open(bot) : await read();
            for (let i = 0; i < Math.min(older, 20); i++) {
                const r = await act("older");
                if (!r.added) break;
            }
            if (older) g = await read();
            return [`# ${g.open.name}`, ...g.entries.map(entryText), g.status ? `(${g.status})` : ""].filter(Boolean).join("\n\n");
        },
    },
    grok_send: {
        description: `Send a message to a bot in Grok Bot. The message goes out from the owner's account, so it starts with the tag "${TAG}". The bot must not treat it as the owner's approval to send, pay or delete.`,
        inputSchema: {
            type: "object",
            properties: { bot: { type: "string" }, text: { type: "string" }, from: { type: "string", description: "The workspace or agent that sends it, added to the tag." } },
            required: ["bot", "text"],
        },
        run: async ({ bot, text, from }) => {
            await open(bot);
            await act("send", undefined, `${TAG}${from ? ` · ${from}` : ""}: ${text}`);
            return `Sent to ${bot}. Read the answer with grok_read in a few seconds.`;
        },
    },
    grok_controls: {
        description: "List every control of Grok Bot's window (role, name, area, state). Use with grok_act for anything the other tools do not cover.",
        inputSchema: { type: "object", properties: {} },
        run: async () => {
            const g = await read();
            return g.controls
                .filter((c) => c.named)
                .map((c) => `[${c.area}${c.group ? ` / ${c.group}` : ""}] ${c.role} "${c.name}"${c.value ? ` = ${c.value.trim()}` : ""}${c.states.length ? ` (${c.states.join(", ")})` : ""} actions: ${c.actions.join(", ")}`)
                .join("\n");
        },
    },
    grok_act: {
        description: "Click, toggle, open or close one control of Grok Bot, found by its role and exact name from grok_controls. Refused for controls that log out, install, delete or hide the window.",
        inputSchema: {
            type: "object",
            properties: { op: { type: "string", enum: ["click", "toggle", "expand", "collapse"] }, role: { type: "string" }, name: { type: "string" } },
            required: ["op", "role", "name"],
        },
        run: async ({ op, role, name }) => {
            if (!["click", "toggle", "expand", "collapse"].includes(op)) throw new Error(`"${op}" is not one of click, toggle, expand, collapse.`);
            const g = await read();
            const c = g.controls.find((x) => x.role === role && x.name === name);
            if (!c) throw new Error(`No ${role} named "${name}" in Grok Bot right now. Call grok_controls.`);
            if (c.risky) throw new Error(`"${name}" logs out, installs, deletes or hides the window. Only the owner clicks it.`);
            await act(op, c);
            return `${op} on ${role} "${name}": done.`;
        },
    },
};

const send = (msg) => process.stdout.write(`${JSON.stringify(msg)}\n`);

createInterface({ input: process.stdin }).on("line", async (line) => {
    let msg;
    try {
        msg = JSON.parse(line);
    } catch {
        return send({ jsonrpc: "2.0", id: null, error: { code: -32700, message: "Parse error" } });
    }
    const { id, method, params } = msg;
    if (id === undefined) return; // a notification, such as notifications/initialized
    if (method === "initialize")
        return send({ jsonrpc: "2.0", id, result: { protocolVersion: params?.protocolVersion ?? "2025-06-18", capabilities: { tools: {} }, serverInfo: { name: "grok-bot", version: "0.1.0" } } });
    if (method === "ping") return send({ jsonrpc: "2.0", id, result: {} });
    if (method === "tools/list")
        return send({ jsonrpc: "2.0", id, result: { tools: Object.entries(tools).map(([name, t]) => ({ name, description: t.description, inputSchema: t.inputSchema })) } });
    if (method === "tools/call") {
        const tool = tools[params?.name];
        if (!tool) return send({ jsonrpc: "2.0", id, error: { code: -32602, message: `Unknown tool ${params?.name}` } });
        try {
            return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: await tool.run(params.arguments ?? {}) }] } });
        } catch (error) {
            return send({ jsonrpc: "2.0", id, result: { content: [{ type: "text", text: String(error.message ?? error) }], isError: true } });
        }
    }
    send({ jsonrpc: "2.0", id, error: { code: -32601, message: `Unknown method ${method}` } });
});
