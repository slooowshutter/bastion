// Bastion voice bench: one page to swap the ears (speech to text), the brain
// and the voice (text to speech) of the voice agent, and compare their delays.
//
//   node tools/voice-bench/server.mjs        then open http://127.0.0.1:7788
//
// Node 22, no packages. The keys stay in this process: the Azure key comes
// from `az` (the company subscription), OpenRouter from OPENROUTER_API_KEY,
// ElevenLabs from ~/.elevenlabs-key. Claude Code runs on the owner's plan.
import http from "node:http";
import { spawn, execFile } from "node:child_process";
import { readFile, mkdtemp } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { join, dirname, extname } from "node:path";
import { fileURLToPath } from "node:url";
import { randomUUID } from "node:crypto";

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, "..", "..");
const PORT = Number(process.env.VOICE_BENCH_PORT || 7788);
const AZURE_RESOURCE = "blendai-east-us-2";
const AZURE_GROUP = "blendai-foundry";
const AZURE_REGION = "eastus2";
const AZURE_LLM = `https://${AZURE_RESOURCE}.openai.azure.com/openai/v1/chat/completions`;
const AZURE_TTS = `https://${AZURE_REGION}.tts.speech.microsoft.com/cognitiveservices/v1`;
const AZURE_TOKEN = `https://${AZURE_REGION}.api.cognitive.microsoft.com/sts/v1.0/issueToken`;
const OPENROUTER = "https://openrouter.ai/api/v1";
const ELEVEN = "https://api.elevenlabs.io/v1";

// The choices the page offers. `kind` says who runs it.
const STT = [
  { id: "azure", label: "Azure Speech", note: "Streams, pause length set by the slider" },
  { id: "browser", label: "Chrome (Google)", note: "Free, microphone only, its own pause rule" },
];
const BRAINS = [
  { id: "cc:claude-haiku-5-5", label: "Haiku 5.5", group: "Claude Code, your plan", kind: "claude" },
  { id: "cc:claude-sonnet-5-5", label: "Sonnet 5.5", group: "Claude Code, your plan", kind: "claude" },
  { id: "cc:claude-opus-5-5", label: "Opus 5.5", group: "Claude Code, your plan", kind: "claude" },
  { id: "or:anthropic/claude-haiku-5.5", label: "Haiku 5.5", group: "OpenRouter API", kind: "openrouter" },
  { id: "or:anthropic/claude-sonnet-5.5", label: "Sonnet 5.5", group: "OpenRouter API", kind: "openrouter" },
  { id: "or:google/gemini-3.8-flash", label: "Gemini 3.8 Flash", group: "OpenRouter API", kind: "openrouter" },
  { id: "or:openai/gpt-6-luna", label: "GPT-6 Luna", group: "OpenRouter API", kind: "openrouter" },
  { id: "az:voice-prototype-gpt-oss-120b", label: "gpt-oss-120b", group: "Azure", kind: "azure" },
  { id: "az:voice-prototype-gpt-5.4-mini", label: "GPT-5.4 mini", group: "Azure", kind: "azure" },
  { id: "az:voice-prototype-DeepSeek-V4.1-Flash", label: "DeepSeek V4.1 Flash", group: "Azure", kind: "azure" },
];
const VOICES = [
  { id: "browser", label: "Mac voice (free)", group: "Chrome", kind: "browser" },
  { id: "az:en-US-Iris:MAI-Voice-2.1-Flash", label: "Iris, MAI-Voice-2.1 Flash", group: "Azure", kind: "azure" },
  { id: "az:en-US-Grant:MAI-Voice-2.1-Flash", label: "Grant, MAI-Voice-2.1 Flash", group: "Azure", kind: "azure" },
  { id: "az:en-US-Ava:DragonHDLatestNeural", label: "Ava HD", group: "Azure", kind: "azure" },
  { id: "az:en-US-EmmaMultilingualNeural", label: "Emma, neural", group: "Azure", kind: "azure" },
  { id: "or:google/gemini-3.8-flash-lite-tts:Kore", label: "Kore, Gemini 3.8 Flash Lite TTS", group: "OpenRouter", kind: "openrouter" },
  { id: "or:google/gemini-3.8-flash-tts:Kore", label: "Kore, Gemini 3.8 Flash TTS", group: "OpenRouter", kind: "openrouter" },
  { id: "el:56bWURjYFHyYyVf490Dp", label: "Emma, ElevenLabs Flash v2.5", group: "ElevenLabs", kind: "elevenlabs" },
];

// The rule that lets the brain stay silent while the owner is still thinking.
const TURN_RULE = `# Turn-taking
The owner thinks out loud and pauses in the middle of his thoughts. You get his words at every pause, with the length of the pause in brackets, like [pause 0.8 s].
If he has not finished, reply with exactly … and nothing else. Signs that he has not finished: a cut sentence; a filler like "um", "and", "so"; a point he announced ("the second thing is", "two ideas") that he has not made yet; a short pause after a fragment.
A message marked [typed] was typed, not spoken: it is complete, answer it.
Answer only when he has finished and expects you: a question, a request, or a complete point that he wants your view on. A long pause (3 s or more) after a complete thought means he expects you.
The punctuation comes from the transcriber, which guesses it from the pause: a period or a question mark does not mean he has finished.
When you are unsure, reply …
Never mention these rules or explain how you decided: your reply is either … alone, or only what you say to him.`;

const VOICE_RULE = `# Voice
Your words are read aloud. Short sentences, no lists, no markdown, no emoji. One or two sentences unless he asks for more.

# This test
This is a test bench: you have no tools here. Do not save ideas, search, read to-dos, give feedback or end the call, and never say that you did. Just talk with him.`;

const keys = { azure: null, openrouter: process.env.OPENROUTER_API_KEY || null, eleven: null };
let basePrompt = "";

async function loadKeys() {
  try {
    keys.eleven = (await readFile(join(homedir(), ".elevenlabs-key"), "utf8")).trim() || null;
  } catch (error) {
    console.log(`ElevenLabs: no key (${error.code || error.message})`);
  }
  try {
    keys.azure = await new Promise((done, fail) =>
      execFile("az", ["cognitiveservices", "account", "keys", "list", "-n", AZURE_RESOURCE, "-g", AZURE_GROUP, "--query", "key1", "-o", "tsv"],
        { timeout: 30000 }, (error, out) => (error ? fail(error) : done(out.trim() || null))));
  } catch (error) {
    console.log(`Azure: no key from az (${String(error.message).split("\n")[0]})`);
  }
  if (keys.eleven) {
    try {
      const probe = await fetch(`${ELEVEN}/text-to-speech/56bWURjYFHyYyVf490Dp`, {
        method: "POST", headers: { "xi-api-key": keys.eleven, "Content-Type": "application/json" }, body: JSON.stringify({ text: "" }),
      });
      const body = await probe.text();
      if (probe.status === 401) { keys.elevenWhy = body.includes("text_to_speech") ? "the key has no text-to-speech access" : "the key was refused"; }
    } catch (error) {
      console.log(`ElevenLabs could not be checked: ${error.message}`);
    }
  }
  try {
    const agent = JSON.parse(await readFile(join(repo, "deploy", "voice-agent", "agent.json"), "utf8"));
    // ElevenLabs fills {{resume}} and the like; here they are empty.
    basePrompt = agent.conversation_config.agent.prompt.prompt.replace(/\{\{[^}]*\}\}/g, "").trim();
  } catch (error) {
    basePrompt = "You are Bastion, a brainstorm partner for the owner. You listen, ask back and push on his ideas.";
    console.log(`The agent's prompt could not be read (${error.message}); a short default is used.`);
  }
}

function available(kind) {
  if (kind === "claude" || kind === "browser") return { ok: true };
  if (kind === "azure") return keys.azure ? { ok: true } : { ok: false, why: "no Azure key: run az login" };
  if (kind === "openrouter") return keys.openrouter ? { ok: true } : { ok: false, why: "OPENROUTER_API_KEY is not set" };
  if (kind === "elevenlabs") return !keys.eleven ? { ok: false, why: "no ~/.elevenlabs-key" } : keys.elevenWhy ? { ok: false, why: keys.elevenWhy } : { ok: true };
  return { ok: false, why: "unknown" };
}

// ---------- Claude Code: one warm process for each talk and model ----------

const claudes = new Map(); // `${talk}|${model}` -> Claude

function cleanEnv() {
  // A server started from a Claude Code chat must not hand its settings on.
  const env = { ...process.env };
  for (const name of Object.keys(env)) {
    if (name === "CLAUDECODE" || name.startsWith("CLAUDE_CODE_") || name === "CLAUDE_CONFIG_DIR") delete env[name];
  }
  return env;
}

class Claude {
  constructor(model, system) {
    this.model = model;
    this.system = system;
    this.chain = Promise.resolve();
    this.listeners = null;
    this.ready = this.start();
  }

  async start() {
    const folder = await mkdtemp(join(tmpdir(), "voice-bench-"));
    this.proc = spawn("claude", [
      "-p", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose",
      "--model", this.model, "--effort", "low", "--system-prompt", this.system, "--tools", "",
      "--strict-mcp-config", "--setting-sources", "", "--no-session-persistence", "--disable-slash-commands",
    ], { cwd: folder, env: cleanEnv(), stdio: ["pipe", "pipe", "pipe"] });
    this.dead = null;
    let rest = "";
    this.proc.stdout.on("data", (chunk) => {
      rest += chunk;
      let at;
      while ((at = rest.indexOf("\n")) >= 0) {
        const line = rest.slice(0, at);
        rest = rest.slice(at + 1);
        if (line.trim()) this.line(line);
      }
    });
    let errors = "";
    this.proc.stderr.on("data", (chunk) => { errors = (errors + chunk).slice(-2000); });
    this.proc.on("error", (error) => this.fail(`claude did not start: ${error.message}`));
    this.proc.on("exit", (code, signal) => this.fail(`claude stopped (${signal || code})${errors ? `: ${errors.trim()}` : ""}`));
  }

  fail(why) {
    this.dead = why;
    if (this.listeners) this.listeners.error(why);
  }

  line(text) {
    let event;
    try { event = JSON.parse(text); } catch { return; }
    if (!this.listeners) return;
    if (event.type === "stream_event") {
      const delta = event.event?.delta;
      if (delta?.type === "text_delta" && delta.text) this.listeners.delta(delta.text);
    } else if (event.type === "result") {
      this.listeners.done(event.is_error ? (event.result || "error") : null);
    }
  }

  // One turn at a time: a turn waits for the one before to end.
  turn(text, out, signal) {
    const run = this.chain.then(() => new Promise((resolve) => {
      if (this.dead) { out.error(this.dead); return resolve(); }
      if (signal.aborted) { out.done(); return resolve(); }
      let cut = false;
      const end = () => { this.listeners = null; signal.removeEventListener("abort", onAbort); resolve(); };
      const onAbort = () => {
        cut = true;
        // Stops the reply early. What was written stays in the session.
        this.send({ type: "control_request", request_id: randomUUID(), request: { subtype: "interrupt" } });
      };
      signal.addEventListener("abort", onAbort);
      this.listeners = {
        delta: (t) => { if (!cut) out.delta(t); },
        done: (error) => { if (error && !cut) out.error(error); else out.done(); end(); },
        error: (why) => { out.error(why); end(); },
      };
      this.send({ type: "user", message: { role: "user", content: text } });
    }));
    this.chain = run;
    return run;
  }

  send(message) {
    if (!this.dead) this.proc.stdin.write(JSON.stringify(message) + "\n");
  }

  stop() {
    this.dead = this.dead || "stopped";
    this.listeners = null;
    this.proc?.kill("SIGTERM");
  }
}

function claudeFor(talk, model, system) {
  const key = `${talk}|${model}`;
  let claude = claudes.get(key);
  if (!claude || claude.dead || claude.system !== system) {
    claude?.stop();
    claude = new Claude(model, system);
    claudes.set(key, claude);
  }
  return claude;
}

async function claudeTurn({ talk, model, system, text }, out, signal) {
  const claude = claudeFor(talk, model, system);
  await claude.ready;
  await claude.turn(text, out, signal);
}

// ---------- OpenAI-style chat (Azure, OpenRouter): no session, the page sends the history ----------

async function chatTurn({ kind, model, system, history }, out, signal) {
  const body = {
    model,
    stream: true,
    messages: [{ role: "system", content: system }, ...history],
  };
  let url, headers;
  if (kind === "azure") {
    url = AZURE_LLM;
    headers = { "api-key": keys.azure };
    body.max_completion_tokens = 600;
    if (model.includes("gpt-oss")) body.reasoning_effort = "low";
  } else {
    url = `${OPENROUTER}/chat/completions`;
    headers = { Authorization: `Bearer ${keys.openrouter}` };
    body.max_tokens = 600;
    body.reasoning = { effort: "low", exclude: true };
  }
  const response = await fetch(url, {
    method: "POST",
    headers: { ...headers, "Content-Type": "application/json" },
    body: JSON.stringify(body),
    signal,
  });
  if (!response.ok) throw new Error(`${response.status}: ${(await response.text()).slice(0, 300)}`);
  const reader = response.body.getReader();
  const decoder = new TextDecoder();
  let rest = "";
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    rest += decoder.decode(value, { stream: true });
    let at;
    while ((at = rest.indexOf("\n")) >= 0) {
      const line = rest.slice(0, at).trim();
      rest = rest.slice(at + 1);
      if (!line.startsWith("data:")) continue;
      const data = line.slice(5).trim();
      if (data === "[DONE]") continue;
      let event;
      try { event = JSON.parse(data); } catch { continue; }
      if (event.error) throw new Error(event.error.message || JSON.stringify(event.error));
      const text = event.choices?.[0]?.delta?.content;
      if (text) out.delta(text);
    }
  }
  out.done();
}

// ---------- Text to speech: raw PCM, 24 kHz, 16 bit, mono, streamed as it comes ----------

function escapeXml(text) {
  return text.replace(/[<>&'"]/g, (c) => ({ "<": "&lt;", ">": "&gt;", "&": "&amp;", "'": "&apos;", '"': "&quot;" })[c]);
}

async function ttsFetch(voice, text, signal) {
  if (voice.startsWith("az:")) {
    const name = voice.slice(3);
    const lang = name.slice(0, 5);
    return fetch(AZURE_TTS, {
      method: "POST",
      signal,
      headers: {
        "Ocp-Apim-Subscription-Key": keys.azure,
        "Content-Type": "application/ssml+xml",
        "X-Microsoft-OutputFormat": "raw-24khz-16bit-mono-pcm",
        "User-Agent": "voice-bench",
      },
      body: `<speak version='1.0' xml:lang='${lang}'><voice name='${escapeXml(name)}'>${escapeXml(text)}</voice></speak>`,
    });
  }
  if (voice.startsWith("or:")) {
    const [, model, name] = voice.match(/^or:(.+):([^:]+)$/) || [];
    return fetch(`${OPENROUTER}/audio/speech`, {
      method: "POST",
      signal,
      headers: { Authorization: `Bearer ${keys.openrouter}`, "Content-Type": "application/json" },
      body: JSON.stringify({ model, voice: name, input: text, response_format: "pcm" }),
    });
  }
  if (voice.startsWith("el:")) {
    return fetch(`${ELEVEN}/text-to-speech/${voice.slice(3)}/stream?output_format=pcm_24000`, {
      method: "POST",
      signal,
      headers: { "xi-api-key": keys.eleven, "Content-Type": "application/json" },
      body: JSON.stringify({ text, model_id: "eleven_flash_v2_5" }),
    });
  }
  throw new Error(`unknown voice ${voice}`);
}

// ---------- HTTP ----------

const TYPES = { ".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8" };

async function readJson(request) {
  let text = "";
  for await (const chunk of request) text += chunk;
  return JSON.parse(text || "{}");
}

function sendJson(response, status, value) {
  response.writeHead(status, { "Content-Type": "application/json" });
  response.end(JSON.stringify(value));
}

async function handle(request, response) {
  const url = new URL(request.url, "http://localhost");
  const path = url.pathname;

  if (request.method === "GET" && (path === "/" || path === "/app.js" || path === "/style.css")) {
    const file = path === "/" ? "index.html" : path.slice(1);
    response.writeHead(200, { "Content-Type": TYPES[extname(file)], "Cache-Control": "no-store" });
    return response.end(await readFile(join(here, file)));
  }

  if (request.method === "GET" && path === "/api/setup") {
    const mark = (list) => list.map((item) => ({ ...item, ...available(item.kind || (item.id === "azure" ? "azure" : "browser")) }));
    return sendJson(response, 200, {
      stt: mark(STT), brains: mark(BRAINS), voices: mark(VOICES),
      prompt: basePrompt, turnRule: TURN_RULE, voiceRule: VOICE_RULE,
    });
  }

  if (request.method === "GET" && path === "/api/azure-token") {
    if (!keys.azure) return sendJson(response, 503, { error: "no Azure key" });
    const answer = await fetch(AZURE_TOKEN, { method: "POST", headers: { "Ocp-Apim-Subscription-Key": keys.azure, "Content-Length": "0" } });
    if (!answer.ok) return sendJson(response, 502, { error: `Azure token: ${answer.status} ${await answer.text()}` });
    return sendJson(response, 200, { token: await answer.text(), region: AZURE_REGION });
  }

  if (request.method === "POST" && path === "/api/brain") {
    const ask = await readJson(request);
    const brain = BRAINS.find((b) => b.id === ask.brain);
    if (!brain) return sendJson(response, 400, { error: `unknown brain ${ask.brain}` });
    const gate = available(brain.kind);
    if (!gate.ok) return sendJson(response, 503, { error: gate.why });
    response.writeHead(200, { "Content-Type": "application/x-ndjson", "Cache-Control": "no-store" });
    const write = (value) => { if (!response.writableEnded) response.write(JSON.stringify(value) + "\n"); };
    const out = {
      delta: (text) => write({ type: "delta", text }),
      done: () => { write({ type: "done" }); response.end(); },
      error: (message) => { write({ type: "error", message }); response.end(); },
    };
    const abort = new AbortController();
    response.on("close", () => { if (!response.writableFinished) abort.abort(); });
    const model = brain.id.slice(3);
    try {
      if (brain.kind === "claude") await claudeTurn({ talk: ask.talk, model, system: ask.system, text: ask.text }, out, abort.signal);
      else await chatTurn({ kind: brain.kind, model, system: ask.system, history: ask.history }, out, abort.signal);
    } catch (error) {
      if (!abort.signal.aborted) out.error(error.message);
      else if (!response.writableEnded) response.end();
    }
    return;
  }

  if (request.method === "POST" && path === "/api/tts") {
    const ask = await readJson(request);
    const voice = VOICES.find((v) => v.id === ask.voice);
    if (!voice || voice.kind === "browser") return sendJson(response, 400, { error: `not a server voice: ${ask.voice}` });
    const gate = available(voice.kind);
    if (!gate.ok) return sendJson(response, 503, { error: gate.why });
    const abort = new AbortController();
    response.on("close", () => { if (!response.writableFinished) abort.abort(); });
    try {
      const answer = await ttsFetch(voice.id, String(ask.text || ""), abort.signal);
      if (!answer.ok) return sendJson(response, 502, { error: `${voice.label}: ${answer.status} ${(await answer.text()).slice(0, 300)}` });
      response.writeHead(200, { "Content-Type": "audio/pcm", "Cache-Control": "no-store" });
      for await (const chunk of answer.body) response.write(chunk);
      response.end();
    } catch (error) {
      if (!abort.signal.aborted && !response.headersSent) sendJson(response, 502, { error: error.message });
      else if (!response.writableEnded) response.end();
    }
    return;
  }

  if (request.method === "POST" && path === "/api/warm") {
    // Starts Claude Code for the talk before the first turn.
    const ask = await readJson(request);
    const brain = BRAINS.find((b) => b.id === ask.brain);
    if (brain?.kind === "claude") claudeFor(ask.talk, brain.id.slice(3), ask.system);
    return sendJson(response, 200, { ok: true });
  }

  if (request.method === "POST" && path === "/api/end") {
    const { talk } = await readJson(request);
    for (const [key, claude] of claudes) if (key.startsWith(`${talk}|`)) { claude.stop(); claudes.delete(key); }
    return sendJson(response, 200, { ok: true });
  }

  sendJson(response, 404, { error: "not found" });
}

await loadKeys();
const server = http.createServer((request, response) => {
  handle(request, response).catch((error) => {
    console.error(`${request.method} ${request.url}: ${error.stack || error.message}`);
    if (!response.headersSent) sendJson(response, 500, { error: error.message });
    else if (!response.writableEnded) response.end();
  });
});
server.listen(PORT, "127.0.0.1", () => {
  const on = (kind) => (available(kind).ok ? "yes" : available(kind).why);
  console.log(`Voice bench on http://127.0.0.1:${PORT}`);
  console.log(`  Claude Code: yes   Azure: ${on("azure")}   OpenRouter: ${on("openrouter")}   ElevenLabs: ${on("elevenlabs")}`);
});
const stopAll = () => { for (const claude of claudes.values()) claude.stop(); process.exit(0); };
process.on("SIGINT", stopAll);
process.on("SIGTERM", stopAll);
