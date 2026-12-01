// The voice bench page: microphone or test clip -> ears -> brain -> voice,
// with the time of every step, kept per setup to compare them.

const $ = (selector) => document.querySelector(selector);
const now = () => performance.now();
const FRAME_MS = 20;
const PCM_RATE = 24000;
const MUTE = new URLSearchParams(location.search).has("mute");
const SPEECH_SDK = "https://cdn.jsdelivr.net/npm/microsoft-cognitiveservices-speech-sdk@1/distrib/browser/microsoft.cognitiveservices.speech.sdk.bundle-min.js";

const store = {
  get(name, fallback) {
    try { return JSON.parse(localStorage.getItem(`voice-bench-${name}`)) ?? fallback; } catch { return fallback; }
  },
  set(name, value) { localStorage.setItem(`voice-bench-${name}`, JSON.stringify(value)); },
};

const app = {
  setup: null,
  config: { output: "speakers", ...store.get("config", { stt: "azure", brain: "cc:claude-haiku-5-5", voice: "az:en-US-Iris:MAI-Voice-2.1-Flash", mode: "smart", pause: 700, reask: 4, lang: "en-US", source: "mic" }) },
  results: store.get("results", []),
  clip: null,
  talk: null,
  running: false,
};

// ---------- small helpers ----------

const escapeHtml = (text) => String(text ?? "").replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
const seconds = (ms) => (ms == null || Number.isNaN(ms) ? "–" : `${(ms / 1000).toFixed(2)} s`);
const median = (values) => {
  const list = values.filter((v) => v != null && !Number.isNaN(v)).sort((a, b) => a - b);
  if (!list.length) return null;
  const mid = Math.floor(list.length / 2);
  return list.length % 2 ? list[mid] : (list[mid - 1] + list[mid]) / 2;
};
// Tags such as <reasoning_effort> sometimes leak into a reply; never read them out.
const stripTags = (text) => text.replace(/<[^>]*>/g, "").replace(/<[^>]*$/, "");
const forVoice = (text) => stripTags(text).replace(/[*_#`>]/g, "").replace(/\s+/g, " ").trim();
const isDots = (text) => /^(…|\.{1,3})$/.test(text);

function option(list, id) { return list.find((item) => item.id === id); }
function label(kind, id) { return option(app.setup[kind], id)?.label ?? id; }
function setupLabel(config) {
  const brain = option(app.setup.brains, config.brain);
  const voice = option(app.setup.voices, config.voice);
  return `${label("stt", config.stt)} · ${brain ? `${brain.label}, ${brain.group}` : config.brain} · ${voice?.label ?? config.voice} · ${config.mode === "smart" ? "when done" : "every pause"}`;
}

function saveConfig() { store.set("config", app.config); }
function saveResults() { store.set("results", app.results); }

function setPill(text, tone = "") {
  const pill = $("#pill");
  pill.textContent = text;
  pill.className = `pill ${tone}`;
}

// ---------- audio in: microphone or clip -> 16 kHz frames ----------

// Every sound of the page goes through one gain: ?mute in the address silences it.
function output(ctx) {
  if (!app.out) {
    app.out = ctx.createGain();
    app.out.gain.value = MUTE ? 0 : 1;
    app.out.connect(ctx.destination);
  }
  return app.out;
}

const TAP = `
class Tap extends AudioWorkletProcessor {
  constructor() { super(); this.ratio = sampleRate / 16000; this.acc = 0; this.sum = 0; this.k = 0; this.out = new Int16Array(320); this.n = 0; this.energy = 0; this.count = 0; }
  process(inputs) {
    const ch = inputs[0][0];
    if (!ch) return true;
    for (let i = 0; i < ch.length; i++) {
      const s = ch[i];
      this.energy += s * s; this.count++;
      this.sum += s; this.k++; this.acc++;
      if (this.acc >= this.ratio) {
        this.acc -= this.ratio;
        const v = Math.max(-1, Math.min(1, this.sum / this.k));
        this.sum = 0; this.k = 0;
        this.out[this.n++] = v * 0x7fff;
        if (this.n === 320) {
          this.port.postMessage({ pcm: this.out.buffer, rms: Math.sqrt(this.energy / this.count) }, [this.out.buffer]);
          this.out = new Int16Array(320); this.n = 0; this.energy = 0; this.count = 0;
        }
      }
    }
    return true;
  }
}
registerProcessor("tap", Tap);`;

// Energy voice detection with a floor that follows the room noise.
class Vad {
  constructor(events) {
    this.events = events;
    this.noise = 0.004;
    this.speaking = false;
    this.voiced = 0;
    this.silent = 0;
    this.lastVoice = now();
  }
  frame(rms) {
    const t = now();
    let threshold = Math.max(this.noise * 3.5, 0.012);
    let needed = 140;
    if (app.speaker?.soundingAt(t)) {
      // On speakers the microphone hears the agent, louder than any threshold: nothing it hears cuts in.
      if (app.config.output === "speakers") { this.voiced = 0; return; }
      // On headphones only a clear voice that lasts cuts in.
      threshold = Math.max(threshold, 0.03);
      needed = 300;
    }
    if (rms > threshold) {
      this.voiced += FRAME_MS;
      this.silent = 0;
      if (!this.speaking && this.voiced >= needed) {
        this.speaking = true;
        this.events.start();
      }
      if (this.speaking) this.lastVoice = t;
    } else {
      this.silent += FRAME_MS;
      this.voiced = Math.max(0, this.voiced - FRAME_MS);
      if (!this.speaking) this.noise = this.noise * 0.97 + rms * 0.03;
      if (this.speaking && this.silent >= 240) {
        this.speaking = false;
        this.events.end(this.lastVoice);
      }
    }
  }
}

class Input {
  constructor(ctx, onFrame) {
    this.ctx = ctx;
    this.onFrame = onFrame;
  }
  async start(source, clip) {
    // A processor can be registered only once in an audio context.
    app.tapLoaded ??= this.ctx.audioWorklet.addModule(URL.createObjectURL(new Blob([TAP], { type: "text/javascript" })));
    await app.tapLoaded;
    this.tap = new AudioWorkletNode(this.ctx, "tap");
    this.tap.port.onmessage = (event) => this.onFrame(event.data);
    const sink = this.ctx.createGain();
    sink.gain.value = 0;
    this.tap.connect(sink).connect(this.ctx.destination);
    if (source === "clip") {
      const audio = await this.ctx.decodeAudioData(await clip.arrayBuffer());
      this.node = this.ctx.createBufferSource();
      this.node.buffer = audio;
      this.node.connect(this.tap);
      this.node.connect(output(this.ctx));
      this.node.onended = () => { this.ended = true; if (app.running) setPill("Clip ended", "calm"); };
      this.node.start();
    } else {
      this.stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true } });
      this.node = this.ctx.createMediaStreamSource(this.stream);
      this.node.connect(this.tap);
    }
  }
  stop() {
    try { this.node?.stop?.(); } catch { /* a clip that already ended */ }
    this.node?.disconnect();
    this.tap?.disconnect();
    this.stream?.getTracks().forEach((track) => track.stop());
  }
}

// ---------- ears ----------

let sdkLoading = null;
function loadSpeechSdk() {
  if (window.SpeechSDK) return Promise.resolve();
  sdkLoading ??= new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = SPEECH_SDK;
    script.onload = resolve;
    script.onerror = () => reject(new Error("the Azure Speech SDK could not be loaded"));
    document.head.append(script);
  });
  return sdkLoading;
}

class AzureEars {
  constructor(events) { this.events = events; }
  async token() {
    const answer = await fetch("/api/azure-token");
    const body = await answer.json();
    if (!answer.ok) throw new Error(body.error);
    return body;
  }
  async start() {
    await loadSpeechSdk();
    const sdk = window.SpeechSDK;
    const { token, region } = await this.token();
    const config = sdk.SpeechConfig.fromAuthorizationToken(token, region);
    config.speechRecognitionLanguage = app.config.lang;
    config.setProperty(sdk.PropertyId.Speech_SegmentationSilenceTimeoutMs, String(app.config.pause));
    this.push = sdk.AudioInputStream.createPushStream(sdk.AudioStreamFormat.getWaveFormatPCM(16000, 16, 1));
    this.recognizer = new sdk.SpeechRecognizer(config, sdk.AudioConfig.fromStreamInput(this.push));
    this.recognizer.recognizing = (_, event) => this.events.interim(event.result.text);
    this.recognizer.recognized = (_, event) => {
      // offset: 100 ns ticks from the start of the stream, which is pushed in real time.
      if (event.result.reason === sdk.ResultReason.RecognizedSpeech && event.result.text) this.events.final(event.result.text, this.started + event.result.offset / 1e4);
    };
    this.recognizer.canceled = (_, event) => {
      if (event.reason === sdk.CancellationReason.Error) this.events.error(`Azure: ${event.errorDetails}`);
    };
    await new Promise((resolve, reject) => this.recognizer.startContinuousRecognitionAsync(resolve, reject));
    // A token lasts ten minutes.
    this.refresh = setInterval(async () => {
      try { this.recognizer.authorizationToken = (await this.token()).token; } catch (error) { this.events.error(`Azure token: ${error.message}`); }
    }, 9 * 60 * 1000);
  }
  frame(pcm) {
    if (!this.push) return;
    this.started ??= now();
    this.push.write(pcm);
  }
  stop() {
    clearInterval(this.refresh);
    this.push?.close();
    this.recognizer?.stopContinuousRecognitionAsync(() => this.recognizer.close(), () => this.recognizer.close());
  }
}

class BrowserEars {
  constructor(events) { this.events = events; }
  async start() {
    const Recognition = window.SpeechRecognition || window.webkitSpeechRecognition;
    if (!Recognition) throw new Error("this browser has no speech recognition; use Chrome");
    this.on = true;
    this.recognition = new Recognition();
    this.recognition.continuous = true;
    this.recognition.interimResults = true;
    this.recognition.lang = app.config.lang;
    this.recognition.onresult = (event) => {
      let interim = "";
      for (let i = event.resultIndex; i < event.results.length; i++) {
        const result = event.results[i];
        if (result.isFinal) {
          if (result[0].transcript.trim()) this.events.final(result[0].transcript.trim(), this.phraseStart ?? now());
          this.phraseStart = null;
        } else interim += result[0].transcript;
      }
      if (interim) { this.phraseStart ??= now(); this.events.interim(interim); }
    };
    this.recognition.onerror = (event) => { if (event.error !== "no-speech" && event.error !== "aborted") this.events.error(`Chrome speech: ${event.error}`); };
    this.recognition.onend = () => { if (this.on) this.recognition.start(); };
    this.recognition.start();
  }
  frame() {}
  stop() { this.on = false; this.recognition?.stop(); }
}

// ---------- voice ----------

// Plays sentences in order. A server voice streams raw PCM; each piece is
// scheduled right after the one before, so the first piece sounds at once.
class Speaker {
  constructor(ctx) {
    this.ctx = ctx;
    this.epoch = 0;
    this.queue = [];
    this.nextTime = 0;
    this.sources = new Set();
    this.spans = [];
  }
  say(text, turn, voiceId) {
    const epoch = this.epoch;
    if (voiceId === "browser") return this.sayBrowser(text, turn, epoch);
    const abort = new AbortController();
    const sentAt = now();
    const answer = fetch("/api/tts", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ voice: voiceId, text }),
      signal: abort.signal,
    });
    this.queue.push({ text, turn, answer, abort, sentAt });
    this.pump(epoch);
  }
  sayBrowser(text, turn, epoch) {
    const utterance = new SpeechSynthesisUtterance(text);
    utterance.lang = app.config.lang;
    if (MUTE) utterance.volume = 0;
    const voices = speechSynthesis.getVoices().filter((v) => v.lang.startsWith(app.config.lang.slice(0, 2)));
    utterance.voice = voices.find((v) => /premium|enhanced/i.test(v.name)) || voices.find((v) => v.localService) || null;
    utterance.onstart = () => {
      if (epoch !== this.epoch) return;
      turn.firstSoundAt ??= now();
      this.spans.push({ text, start: now(), end: Infinity, turn });
    };
    utterance.onend = () => {
      const span = this.spans.find((s) => s.text === text && s.end === Infinity);
      if (span) { span.end = now(); turn.speech += (span.end - span.start) / 1000; }
    };
    speechSynthesis.speak(utterance);
  }
  async pump(epoch) {
    if (this.pumping) return;
    this.pumping = true;
    try {
      while (this.queue.length && epoch === this.epoch) {
        const item = this.queue.shift();
        let answer;
        try { answer = await item.answer; } catch (error) { if (epoch === this.epoch) item.turn.fail(`voice: ${error.message}`); continue; }
        if (!answer.ok) {
          const body = await answer.json().catch(() => ({}));
          if (epoch === this.epoch) item.turn.fail(body.error || `voice: HTTP ${answer.status}`);
          continue;
        }
        const reader = answer.body.getReader();
        let carry = null;
        let span = null;
        for (;;) {
          const { value, done } = await reader.read();
          if (done || epoch !== this.epoch) break;
          let bytes = value;
          if (carry) { bytes = new Uint8Array(carry.length + value.length); bytes.set(carry); bytes.set(value, carry.length); carry = null; }
          if (bytes.length % 2) { carry = bytes.slice(-1); bytes = bytes.slice(0, -1); }
          if (!bytes.length) continue;
          const samples = bytes.length / 2;
          const at = this.schedule(new Int16Array(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.length)));
          if (!span) {
            const start = now() + (at - this.ctx.currentTime) * 1000;
            span = { text: item.text, start, end: start, turn: item.turn };
            this.spans.push(span);
            item.turn.firstSoundAt ??= start;
          }
          span.end += (samples / PCM_RATE) * 1000;
          item.turn.speech += samples / PCM_RATE;
        }
      }
    } finally {
      this.pumping = false;
      if (this.queue.length && epoch === this.epoch) this.pump(epoch);
    }
  }
  schedule(int16) {
    const buffer = this.ctx.createBuffer(1, int16.length, PCM_RATE);
    const channel = buffer.getChannelData(0);
    for (let i = 0; i < int16.length; i++) channel[i] = int16[i] / 0x8000;
    const source = this.ctx.createBufferSource();
    source.buffer = buffer;
    source.connect(output(this.ctx));
    const at = Math.max(this.ctx.currentTime + 0.03, this.nextTime);
    source.start(at);
    source.onended = () => this.sources.delete(source);
    this.sources.add(source);
    this.nextTime = at + buffer.duration;
    return at;
  }
  soundingAt(t) {
    return this.spans.some((s) => s.start <= t && t <= s.end) || (speechSynthesis.speaking && t >= now() - 50);
  }
  playing() {
    return this.ctx.currentTime < this.nextTime - 0.01 || speechSynthesis.speaking || this.queue.length > 0 || this.pumping;
  }
  // What the owner has heard of a turn when he cut in.
  heard(turn) {
    const t = now();
    return this.spans.filter((s) => s.turn === turn && s.start <= t).map((s) => s.text).join(" ");
  }
  stop() {
    this.epoch++;
    // Sound that was scheduled but is now cut never played.
    const t = now();
    for (const span of this.spans) if (span.end > t) span.end = t;
    for (const item of this.queue) item.abort.abort();
    this.queue = [];
    for (const source of this.sources) { try { source.stop(); } catch { /* already stopped */ } }
    this.sources.clear();
    this.nextTime = 0;
    speechSynthesis.cancel();
  }
}

// ---------- a turn: one call to the brain, and what it costs in time ----------

class Turn {
  constructor(talk, you, endOfSpeech, finalAt) {
    this.talk = talk;
    this.config = { ...app.config };
    this.you = you;
    this.endOfSpeech = endOfSpeech;
    this.finalAt = finalAt;
    this.reply = "";
    this.speech = 0;
    this.outcome = "thinking";
    this.record = null;
  }
  fail(message) {
    this.error = this.error ? `${this.error}; ${message}` : message;
    this.talk.view.update(this);
  }
  finish(outcome) {
    if (this.record) {
      // A turn that had ended and was still being read out when he cut in.
      if (outcome === "cut" && this.record.outcome === "answered") {
        this.record.outcome = "cut";
        saveResults();
        renderResults();
        this.talk.view.update(this);
      }
      return;
    }
    this.outcome = outcome;
    if (outcome === "skipped") {
      // He went on before the brain had decided anything: not a result.
      this.record = { outcome };
      this.talk.view.update(this);
      return;
    }
    const c = this.config;
    this.record = {
      at: new Date().toISOString(),
      talk: this.talk.id,
      setup: setupLabel(c),
      stt: c.stt, brain: c.brain, voice: c.voice, mode: c.mode, pause: c.pause, typed: this.typed || false, reasked: this.reasked || false,
      you: this.you, reply: forVoice(this.reply), outcome,
      ears_ms: this.typed ? null : this.finalAt - this.endOfSpeech,
      first_token_ms: this.firstTokenAt ? this.firstTokenAt - this.sentAt : null,
      decided_ms: this.decidedAt ? this.decidedAt - this.sentAt : null,
      brain_ms: this.firstSentenceAt ? this.firstSentenceAt - this.sentAt : null,
      voice_ms: this.firstSoundAt && this.firstSentenceAt ? this.firstSoundAt - this.firstSentenceAt : null,
      first_sound_ms: this.firstSoundAt ? this.firstSoundAt - this.endOfSpeech : null,
      speech_s: Math.round(this.speech * 10) / 10,
      error: this.error || null,
      rating: 0, wrong: false,
    };
    app.results.unshift(this.record);
    saveResults();
    renderResults();
    this.talk.view.update(this);
  }
}

// Breaks the stream of the brain into sentences for the voice.
class Sentences {
  constructor(emit) { this.buffer = ""; this.emit = emit; }
  push(text) {
    this.buffer += text;
    for (;;) {
      const match = this.buffer.match(/^([\s\S]*?[.!?…])\s+(?=\S)/);
      if (match) { this.send(match[1]); this.buffer = this.buffer.slice(match[0].length); continue; }
      if (this.buffer.length > 180) {
        const cut = Math.max(this.buffer.lastIndexOf(", ", 160), this.buffer.lastIndexOf(" ", 160));
        if (cut > 40) { this.send(this.buffer.slice(0, cut + 1)); this.buffer = this.buffer.slice(cut + 1); continue; }
      }
      break;
    }
  }
  flush() { this.send(this.buffer); this.buffer = ""; }
  send(text) { const clean = forVoice(text); if (clean) this.emit(clean); }
}

// ---------- the talk ----------

class Talk {
  constructor(view) {
    this.id = crypto.randomUUID();
    this.view = view;
    this.history = [];
    this.pending = [];
    this.note = null;
    this.current = null;
  }

  system() {
    const base = $("#prompt-base").value.trim();
    const parts = [base, $("#prompt-voice").value.trim()];
    if (app.config.mode === "smart") parts.push($("#prompt-turn").value.trim());
    return parts.filter(Boolean).join("\n\n");
  }

  busy() { return this.current && !this.current.record; }

  warm() {
    fetch("/api/warm", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ talk: this.id, brain: app.config.brain, system: this.system() }) }).catch(() => {});
  }

  // He started to speak: anything the agent was about to say, or saying, stops.
  cutIn() {
    clearTimeout(this.reaskTimer);
    const turn = this.current;
    if (!turn || !app.speaker) return;
    if (turn.record && !app.speaker.playing()) return;
    const heard = app.speaker.heard(turn);
    if (app.speaker.playing()) this.lastCutIn = now();
    app.speaker.stop();
    if (heard) {
      turn.abort?.abort();
      this.note = `[He cut you off. He heard only: "${heard}"]`;
      this.replaceLastAnswer(`${heard} [cut off]`);
      turn.finish("cut");
    } else if (turn.decision === "answer") {
      // It was about to answer while he still had more to say: an early answer he never heard.
      turn.abort?.abort();
      this.dropEarly(turn);
    } else if (!turn.record) {
      // The brain has not decided yet: let it decide in silence, to know if it would have waited.
      turn.muted = true;
    }
  }

  dropEarly(turn) {
    this.note = "[He went on talking before you spoke. He did not hear your last answer.]";
    this.replaceLastAnswer("…");
    turn.finish("dropped");
  }

  replaceLastAnswer(text) {
    const last = this.history[this.history.length - 1];
    if (last?.role === "assistant") last.content = text;
    else this.history.push({ role: "assistant", content: text });
  }

  heardFinal(text, endOfSpeech, startedAt) {
    // Words that began while the agent was speaking, with no cut-in, are its own voice heard back.
    if (startedAt != null && app.speaker?.soundingAt(startedAt + 150) && !(this.lastCutIn >= startedAt - 300)) {
      this.view.echo(text);
      return;
    }
    this.pending.push(text);
    this.lastEnd = endOfSpeech;
    this.lastFinal = now();
    clearTimeout(this.waitForEnd);
    // Azure gives a final only after a pause, so it is sent at once. Chrome can give one mid-sentence.
    if (app.config.stt === "azure" || !app.vad?.speaking) this.send();
    else this.waitForEnd = setTimeout(() => this.send(), 1500);
  }

  speechEnded() {
    // A final that came while he was still talking is sent once he stops.
    clearTimeout(this.waitForEnd);
    if (this.pending.length && this.lastFinal) this.send();
  }

  send() {
    clearTimeout(this.reaskTimer);
    if (!this.pending.length) return;
    const you = this.pending.join(" ");
    this.pending = [];
    const end = app.vad?.lastVoice ?? this.lastEnd ?? now();
    const pause = (now() - end) / 1000;
    const words = app.config.mode === "smart" ? `${you} [pause ${pause.toFixed(1)} s]` : you;
    this.ask(new Turn(this, you, end, this.lastFinal ?? now()), words);
  }

  typed(text) {
    this.cutIn();
    const turn = new Turn(this, text, now(), now());
    turn.typed = true;
    this.ask(turn, app.config.mode === "smart" ? `${text} [typed]` : text);
  }

  reask() {
    const seconds = app.config.reask;
    const turn = new Turn(this, "", now() - seconds * 1000, now());
    turn.reasked = true;
    this.ask(turn, `[pause ${seconds.toFixed(1)} s: he is still silent]`);
  }

  async ask(turn, words) {
    if (this.busy()) {
      this.cutIn();
      // A silent decision still running is given up: the new words matter more.
      if (this.busy()) { this.current.abort?.abort(); this.replaceLastAnswer("…"); this.current.finish("skipped"); }
    }
    this.current = turn;
    const message = this.note ? `${this.note}\n${words}` : words;
    this.note = null;
    this.history.push({ role: "user", content: message });
    turn.message = message;
    this.view.add(turn);
    setPill("Thinking", "warm");

    const sentences = new Sentences((sentence) => {
      turn.firstSentenceAt ??= now();
      setPill("Speaking", "hot");
      app.speaker.say(sentence, turn, turn.config.voice);
    });
    turn.abort = new AbortController();
    turn.sentAt = now();
    let raw = "";
    try {
      const answer = await fetch("/api/brain", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ talk: this.id, brain: turn.config.brain, system: this.system(), text: message, history: this.history }),
        signal: turn.abort.signal,
      });
      if (!answer.ok) throw new Error((await answer.json().catch(() => ({}))).error || `HTTP ${answer.status}`);
      const reader = answer.body.getReader();
      const decoder = new TextDecoder();
      let rest = "";
      for (;;) {
        const { value, done } = await reader.read();
        if (done) break;
        rest += decoder.decode(value, { stream: true });
        let at;
        while ((at = rest.indexOf("\n")) >= 0) {
          const line = rest.slice(0, at);
          rest = rest.slice(at + 1);
          if (!line.trim()) continue;
          const event = JSON.parse(line);
          if (event.type === "error") throw new Error(event.message);
          if (event.type !== "delta") continue;
          turn.firstTokenAt ??= now();
          raw += event.text;
          turn.reply = raw;
          if (!turn.decision) {
            const seen = stripTags(raw).trim();
            if (!seen || (turn.config.mode === "smart" && isDots(seen))) continue;
            turn.decision = "answer";
            turn.decidedAt = now();
            if (turn.muted) { turn.abort.abort(); this.dropEarly(turn); return; }
            sentences.push(stripTags(raw).replace(/^\s*(…|\.{3})\s*/, ""));
          } else {
            sentences.push(event.text);
          }
          this.view.update(turn);
        }
      }
      if (turn.record) return;
      this.history.push({ role: "assistant", content: raw.trim() || "…" });
      if (!turn.decision) {
        turn.decidedAt = now();
        turn.decision = "wait";
        turn.finish(stripTags(raw).trim() ? "waited" : "empty");
        if (turn.muted) return;
        setPill("Kept listening", "calm");
        if (turn.config.mode === "smart" && !turn.reasked) this.reaskTimer = setTimeout(() => this.reask(), app.config.reask * 1000);
        return;
      }
      sentences.flush();
      await this.whenQuiet(turn);
      if (!turn.record) turn.finish(turn.error ? "error" : "answered");
      setPill(app.running ? "Listening" : "Idle");
    } catch (error) {
      if (turn.abort.signal.aborted) return;
      turn.fail(error.message);
      turn.finish("error");
      setPill("Error", "bad");
    }
  }

  // The turn ends when its last sentence has been played.
  async whenQuiet(turn) {
    while (!turn.record && app.speaker.playing()) await new Promise((r) => setTimeout(r, 100));
  }

  end() {
    clearTimeout(this.reaskTimer);
    app.speaker?.stop();
    this.current?.abort?.abort();
    fetch("/api/end", { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ talk: this.id }) }).catch(() => {});
  }
}

// ---------- the talk on screen ----------

const OUTCOME = {
  answered: ["", ""],
  waited: ["Kept listening", "calm"],
  empty: ["Said nothing", "calm"],
  cut: ["You cut in", "warm"],
  dropped: ["Early answer, dropped", "warm"],
  skipped: ["You went on", "calm"],
  error: ["Error", "bad"],
  thinking: ["Thinking", "warm"],
};

const view = {
  turns: new Map(),
  clear() { $("#log").innerHTML = '<p class="empty">Press Start and talk, or type below.</p>'; this.turns.clear(); },
  interim(text) {
    let line = $("#log .interim");
    if (!text) { line?.remove(); return; }
    if (!line) {
      $("#log .empty")?.remove();
      line = document.createElement("div");
      line.className = "bubble you interim";
      $("#log").append(line);
    }
    line.textContent = text;
    this.scroll();
  },
  add(turn) {
    $("#log .empty")?.remove();
    $("#log .interim")?.remove();
    const block = document.createElement("div");
    block.className = "exchange";
    block.innerHTML = turn.you
      ? `<div class="bubble you">${escapeHtml(turn.you)}</div><div class="bubble agent"><span class="text"></span><div class="chips"></div></div>`
      : `<div class="silence">${escapeHtml(turn.message.replace(/^\[|\]$/g, ""))}</div><div class="bubble agent"><span class="text"></span><div class="chips"></div></div>`;
    $("#log").append(block);
    this.turns.set(turn, block);
    this.update(turn);
  },
  update(turn) {
    const block = this.turns.get(turn);
    if (!block) return;
    const agent = block.querySelector(".agent");
    const text = forVoice(turn.reply);
    const r = turn.record;
    const waiting = turn.decision === "wait" || (!turn.decision && turn.config.mode === "smart" && isDots(stripTags(turn.reply).trim()));
    agent.classList.toggle("quiet", waiting || (!text && !!r));
    agent.querySelector(".text").textContent = waiting ? "…" : text || (r ? "" : "…");
    const [name, tone] = OUTCOME[r?.outcome ?? turn.outcome] ?? ["", ""];
    const chips = [];
    if (name) chips.push(`<span class="chip ${tone}">${name}</span>`);
    if (r?.first_sound_ms != null) chips.push(`<span class="chip strong">${seconds(r.first_sound_ms)} to first sound</span>`);
    if (r?.ears_ms != null) chips.push(`<span class="chip">ears ${seconds(r.ears_ms)}</span>`);
    if (r?.brain_ms != null) chips.push(`<span class="chip">brain ${seconds(r.brain_ms)}</span>`);
    else if (r?.decided_ms != null) chips.push(`<span class="chip">decided in ${seconds(r.decided_ms)}</span>`);
    if (r?.voice_ms != null) chips.push(`<span class="chip">voice ${seconds(r.voice_ms)}</span>`);
    if (turn.error) chips.push(`<span class="chip bad" title="${escapeHtml(turn.error)}">${escapeHtml(turn.error.slice(0, 90))}</span>`);
    agent.querySelector(".chips").innerHTML = chips.join("");
    this.scroll();
  },
  echo(text) {
    const line = document.createElement("div");
    line.className = "silence";
    line.textContent = `Ignored its own voice: "${text.slice(0, 60)}"`;
    $("#log").append(line);
    this.scroll();
  },
  scroll() { const log = $("#log"); log.scrollTop = log.scrollHeight; },
};

// ---------- results ----------

function renderResults() {
  const groups = new Map();
  for (const r of app.results) {
    if (!groups.has(r.setup)) groups.set(r.setup, []);
    groups.get(r.setup).push(r);
  }
  const rows = [...groups.entries()].map(([setup, list]) => {
    const spoken = list.filter((r) => r.first_sound_ms != null);
    const up = list.filter((r) => r.rating > 0).length;
    const down = list.filter((r) => r.rating < 0).length;
    return {
      setup,
      n: list.length,
      sound: median(spoken.filter((r) => !r.typed && !r.reasked).map((r) => r.first_sound_ms)),
      ears: median(list.map((r) => r.ears_ms)),
      brain: median(list.map((r) => r.brain_ms)),
      voice: median(list.map((r) => r.voice_ms)),
      decided: median(list.filter((r) => r.outcome === "waited").map((r) => r.decided_ms)),
      waits: list.filter((r) => r.outcome === "waited").length,
      early: list.filter((r) => r.outcome === "dropped").length,
      cuts: list.filter((r) => r.outcome === "cut").length,
      wrong: list.filter((r) => r.wrong).length,
      rating: up + down ? `${up}↑ ${down}↓` : "–",
      errors: list.filter((r) => r.outcome === "error").length,
    };
  }).sort((a, b) => (a.sound ?? 1e9) - (b.sound ?? 1e9));
  const best = rows.find((r) => r.sound != null)?.sound;
  $("#summary").innerHTML = rows.length
    ? `<thead><tr><th>Setup</th><th title="End of your words to the first sound, spoken turns only">First sound</th><th>Ears</th><th>Brain</th><th>Voice</th><th title="How long a 'keep listening' decision took">Wait call</th><th title="Times it kept listening while you were not done">Waits</th><th title="Times it was about to answer while you were not done: the answer was dropped before you heard it">Too early</th><th title="Times you talked over its voice">Cut in</th><th title="Turns you marked as the wrong moment">Wrong</th><th>Rating</th></tr></thead><tbody>${rows.map((r) => `<tr>
        <td class="setup-cell">${escapeHtml(r.setup)} <span class="tiny">· ${r.n} turn${r.n > 1 ? "s" : ""}</span>${r.errors ? ` <span class="chip bad">${r.errors} error${r.errors > 1 ? "s" : ""}</span>` : ""}</td>
        <td class="num ${r.sound != null && r.sound === best ? "best" : ""}">${seconds(r.sound)}</td>
        <td class="num">${seconds(r.ears)}</td><td class="num">${seconds(r.brain)}</td><td class="num">${seconds(r.voice)}</td>
        <td class="num">${seconds(r.decided)}</td><td class="num">${r.waits}</td><td class="num">${r.early}</td><td class="num">${r.cuts}</td><td class="num">${r.wrong}</td>
        <td class="num">${r.rating}</td></tr>`).join("")}</tbody>`
    : '<tbody><tr><td class="empty">No turns yet.</td></tr></tbody>';

  $("#turns").innerHTML = app.results.length
    ? `<thead><tr><th>When</th><th>You</th><th>Answer</th><th>First sound</th><th>Ears</th><th>Brain</th><th>Voice</th><th></th></tr></thead><tbody>${app.results.slice(0, 200).map((r, i) => `<tr data-i="${i}">
        <td class="dim nowrap">${new Date(r.at).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", second: "2-digit" })}<br><span class="tiny">${escapeHtml(r.setup)}</span></td>
        <td class="text-cell">${escapeHtml(r.you || "(silence)")}${r.typed ? ' <span class="tiny">typed</span>' : ""}</td>
        <td class="text-cell">${r.outcome === "answered" ? "" : `<span class="chip ${OUTCOME[r.outcome]?.[1] ?? ""}">${OUTCOME[r.outcome]?.[0] ?? r.outcome}</span> `}${escapeHtml(r.reply)}${r.error ? `<br><span class="tiny bad-text">${escapeHtml(r.error)}</span>` : ""}</td>
        <td class="num">${seconds(r.first_sound_ms)}</td><td class="num">${seconds(r.ears_ms)}</td><td class="num">${seconds(r.brain_ms ?? r.decided_ms)}</td><td class="num">${seconds(r.voice_ms)}</td>
        <td class="nowrap marks">
          <button type="button" class="mark ${r.rating > 0 ? "on" : ""}" data-act="up" title="Good answer">↑</button>
          <button type="button" class="mark ${r.rating < 0 ? "on" : ""}" data-act="down" title="Bad answer">↓</button>
          <button type="button" class="mark ${r.wrong ? "on warn" : ""}" data-act="wrong" title="Wrong moment: it answered too early, or kept listening when you were done">✗ moment</button>
        </td></tr>`).join("")}</tbody>`
    : "";
}

$("#turns").addEventListener("click", (event) => {
  const button = event.target.closest("button[data-act]");
  if (!button) return;
  const record = app.results[Number(button.closest("tr").dataset.i)];
  if (button.dataset.act === "up") record.rating = record.rating > 0 ? 0 : 1;
  if (button.dataset.act === "down") record.rating = record.rating < 0 ? 0 : -1;
  if (button.dataset.act === "wrong") record.wrong = !record.wrong;
  saveResults();
  renderResults();
});

$("#export").addEventListener("click", () => {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([JSON.stringify(app.results, null, 2)], { type: "application/json" }));
  link.download = `voice-bench-${new Date().toISOString().slice(0, 16).replace(":", "")}.json`;
  link.click();
});

$("#clear").addEventListener("click", () => {
  if (!app.results.length) return;
  app.results = [];
  saveResults();
  renderResults();
});

// ---------- controls ----------

function fillSelect(select, list, value) {
  const groups = new Map();
  for (const item of list) {
    const group = item.group || "";
    if (!groups.has(group)) groups.set(group, []);
    groups.get(group).push(item);
  }
  select.innerHTML = [...groups.entries()].map(([group, items]) => {
    const options = items.map((item) => `<option value="${escapeHtml(item.id)}" ${item.ok ? "" : "disabled"}>${escapeHtml(item.label)}${item.ok ? "" : ` (${escapeHtml(item.why)})`}</option>`).join("");
    return group ? `<optgroup label="${escapeHtml(group)}">${options}</optgroup>` : options;
  }).join("");
  if (list.some((item) => item.id === value && item.ok)) select.value = value;
}

function segmented(id, key, onChange) {
  const group = $(id);
  const paint = () => group.querySelectorAll("button").forEach((b) => b.classList.toggle("on", b.dataset.value === app.config[key]));
  group.addEventListener("click", (event) => {
    const button = event.target.closest("button");
    if (!button || button.disabled) return;
    app.config[key] = button.dataset.value;
    saveConfig();
    paint();
    onChange?.();
  });
  paint();
}

function notes() {
  $("#stt-note").textContent = option(app.setup.stt, app.config.stt)?.note ?? "";
  const brain = option(app.setup.brains, app.config.brain);
  $("#brain-note").textContent = brain?.kind === "claude" ? "Runs claude on your plan, kept warm for the talk" : brain?.group ?? "";
  const voice = option(app.setup.voices, app.config.voice);
  $("#voice-note").textContent = voice?.kind === "browser" ? "Speaks with a voice of this Mac" : `${voice?.group ?? ""}, streamed sentence by sentence`;
  $("#talk-config").textContent = setupLabel(app.config);
  const clip = app.config.source === "clip";
  $("#clip-row").hidden = !clip;
  const browserEars = $("#stt").querySelector('option[value="browser"]');
  if (browserEars) browserEars.disabled = clip;
  if (clip && app.config.stt === "browser") { app.config.stt = "azure"; $("#stt").value = "azure"; saveConfig(); }
}

function bindRange(id, key, show) {
  const input = $(id);
  input.value = app.config[key];
  const paint = () => { $(`${id}-out`).textContent = show(Number(input.value)); };
  input.addEventListener("input", () => { app.config[key] = Number(input.value); saveConfig(); paint(); });
  paint();
}

function bindPrompt() {
  const saved = store.get("prompt", null);
  const fill = (values) => {
    $("#prompt-base").value = values.base;
    $("#prompt-turn").value = values.turn;
    $("#prompt-voice").value = values.voice;
  };
  const defaults = { base: app.setup.prompt, turn: app.setup.turnRule, voice: app.setup.voiceRule };
  fill(saved ?? defaults);
  for (const id of ["#prompt-base", "#prompt-turn", "#prompt-voice"]) {
    $(id).addEventListener("change", () => {
      store.set("prompt", { base: $("#prompt-base").value, turn: $("#prompt-turn").value, voice: $("#prompt-voice").value });
      newTalk();
    });
  }
  $("#prompt-reset").addEventListener("click", () => { localStorage.removeItem("voice-bench-prompt"); fill(defaults); newTalk(); });
}

function newTalk() {
  app.talk?.end();
  app.talk = new Talk(view);
  app.talk.warm();
  view.clear();
}

// A change of setup while talking applies to the next turn; Claude Code
// keeps one session for each model in the talk.
for (const [id, key] of [["#stt", "stt"], ["#brain", "brain"], ["#voice", "voice"], ["#lang", "lang"]]) {
  $(id).addEventListener("change", (event) => {
    app.config[key] = event.target.value;
    saveConfig();
    notes();
    if (key === "brain") app.talk?.warm();
    if (app.running && (key === "stt" || key === "lang")) restartEars();
  });
}

// ---------- start and stop ----------

async function startEars() {
  const events = {
    interim: (text) => view.interim(text),
    final: (text, startedAt) => { view.interim(""); app.talk.heardFinal(text, app.vad.lastVoice, startedAt); },
    error: (message) => { setPill("Ears error", "bad"); showError(message); },
  };
  app.ears = app.config.stt === "browser" ? new BrowserEars(events) : new AzureEars(events);
  await app.ears.start();
}

async function restartEars() {
  app.ears?.stop();
  try { await startEars(); } catch (error) { showError(error.message); }
}

// The default output's name tells built-in speakers from headphones.
async function guessOutput() {
  try {
    const devices = await navigator.mediaDevices.enumerateDevices();
    const out = devices.find((d) => d.kind === "audiooutput" && d.deviceId === "default") || devices.find((d) => d.kind === "audiooutput");
    if (!out?.label) return;
    app.config.output = /speaker|display|monitor|hdmi/i.test(out.label) ? "speakers" : "headphones";
    saveConfig();
    document.querySelectorAll("#output button").forEach((b) => b.classList.toggle("on", b.dataset.value === app.config.output));
  } catch (error) {
    showError(`Could not read the sound output: ${error.message}`);
  }
}

$("#edit-prompt").addEventListener("click", (event) => {
  event.preventDefault();
  $("#prompt").open = true;
  $("#prompt").scrollIntoView({ behavior: "smooth" });
});

// Space bar: cut the agent off, whatever the sound output.
document.addEventListener("keydown", (event) => {
  if (event.code !== "Space" || event.target.closest("input, textarea, select")) return;
  // Also on a focused button: the space bar must not press Stop.
  event.preventDefault();
  app.talk?.cutIn();
});

function showError(message) {
  const line = document.createElement("div");
  line.className = "silence bad-text";
  line.textContent = message;
  $("#log").append(line);
  view.scroll();
}

async function start() {
  if (app.config.source === "clip" && !app.clip) { showError("Record or load a clip first."); return; }
  $("#start").disabled = true;
  try {
    app.ctx ??= new AudioContext();
    await app.ctx.resume();
    app.speaker ??= new Speaker(app.ctx);
    app.talk ??= new Talk(view);
    app.vad = new Vad({
      start: () => { setPill("You're talking", "hot"); app.talk.cutIn(); },
      end: () => { setPill("Pause", "calm"); app.talk.speechEnded(); },
    });
    app.input = new Input(app.ctx, ({ pcm, rms }) => {
      app.vad.frame(rms);
      app.ears?.frame(pcm);
      $("#meter").style.width = `${Math.min(100, rms * 900)}%`;
    });
    await startEars();
    await app.input.start(app.config.source, app.clip);
    if (!app.outputChosen) await guessOutput();
    app.running = true;
    setPill("Listening");
    $("#start").textContent = "Stop";
    $("#start").classList.add("stop");
  } catch (error) {
    showError(`Could not start: ${error.message}`);
    stop();
  } finally {
    $("#start").disabled = false;
  }
}

function stop() {
  app.running = false;
  app.input?.stop();
  app.ears?.stop();
  app.ears = null;
  // Stopping is not a cut-in: what was being said counts as answered.
  const turn = app.talk?.current;
  if (turn && !turn.record) { turn.abort?.abort(); turn.finish(turn.decision === "answer" ? "answered" : "skipped"); }
  app.speaker?.stop();
  clearTimeout(app.talk?.reaskTimer);
  $("#meter").style.width = "0%";
  $("#start").textContent = "Start talking";
  $("#start").classList.remove("stop");
  setPill("Idle");
}

$("#start").addEventListener("click", () => (app.running ? stop() : start()));
$("#new").addEventListener("click", () => { const was = app.running; if (was) stop(); newTalk(); });

$("#typed").addEventListener("submit", async (event) => {
  event.preventDefault();
  const text = $("#typed-text").value.trim();
  if (!text) return;
  $("#typed-text").value = "";
  app.ctx ??= new AudioContext();
  await app.ctx.resume();
  app.speaker ??= new Speaker(app.ctx);
  app.talk ??= new Talk(view);
  app.talk.typed(text);
});

// ---------- test clip ----------

let recorder = null;
$("#record").addEventListener("click", async () => {
  const button = $("#record");
  if (recorder) { recorder.stop(); return; }
  try {
    const stream = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } });
    const parts = [];
    const began = Date.now();
    recorder = new MediaRecorder(stream);
    recorder.ondataavailable = (event) => parts.push(event.data);
    recorder.onstop = () => {
      stream.getTracks().forEach((track) => track.stop());
      app.clip = new Blob(parts, { type: recorder.mimeType });
      const length = Math.round((Date.now() - began) / 1000);
      $("#clip-name").textContent = `Recorded clip, ${Math.floor(length / 60)}:${String(length % 60).padStart(2, "0")}`;
      const save = $("#clip-save");
      save.href = URL.createObjectURL(app.clip);
      save.hidden = false;
      recorder = null;
      button.classList.remove("recording");
      button.querySelector("span:last-child").textContent = "Record a clip";
    };
    recorder.start();
    button.classList.add("recording");
    button.querySelector("span:last-child").textContent = "Stop recording";
  } catch (error) {
    showError(`Recording: ${error.message}`);
  }
});

$("#clip-file").addEventListener("change", (event) => {
  const file = event.target.files[0];
  if (!file) return;
  app.clip = file;
  $("#clip-name").textContent = file.name;
  $("#clip-save").hidden = true;
});

// ---------- boot ----------

async function boot() {
  app.setup = await (await fetch("/api/setup")).json();
  fillSelect($("#stt"), app.setup.stt, app.config.stt);
  fillSelect($("#brain"), app.setup.brains, app.config.brain);
  fillSelect($("#voice"), app.setup.voices, app.config.voice);
  app.config.source = "mic";
  app.config.stt = $("#stt").value;
  app.config.brain = $("#brain").value;
  app.config.voice = $("#voice").value;
  $("#lang").value = app.config.lang;
  segmented("#mode", "mode", () => { notes(); app.talk?.warm(); });
  segmented("#source", "source", () => { if (app.running) stop(); notes(); });
  segmented("#output", "output", () => { app.outputChosen = true; });
  bindRange("#pause", "pause", (v) => `${(v / 1000).toFixed(1)} s`);
  bindRange("#reask", "reask", (v) => `${v} s`);
  bindPrompt();
  notes();
  saveConfig();
  app.talk = new Talk(view);
  app.talk.warm();
  renderResults();
  speechSynthesis.getVoices();
}

boot().catch((error) => showError(`The bench could not start: ${error.message}`));
