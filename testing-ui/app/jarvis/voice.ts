// The ears and the voice of the Jarvis demo: Azure Speech, as Bastion's own voice agent (part 23). English and French
// are found by themselves. Without an Azure token the browser's own speech (Chrome) and voice take over.

const SPEECH_SDK = "https://cdn.jsdelivr.net/npm/microsoft-cognitiveservices-speech-sdk@1/distrib/browser/microsoft.cognitiveservices.speech.sdk.bundle-min.js";

// The SDK has no types here: it is loaded by a script tag, as tools/voice-bench does.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Sdk = any;

let sdk: Promise<Sdk> | null = null;
function loadSdk(): Promise<Sdk> {
    const ready = () => (window as unknown as { SpeechSDK?: Sdk }).SpeechSDK;
    return (sdk ??= new Promise((resolve, reject) => {
        if (ready()) return resolve(ready());
        const script = document.createElement("script");
        script.src = SPEECH_SDK;
        script.onload = () => resolve(ready());
        script.onerror = () => {
            sdk = null;
            reject(new Error("the Azure Speech SDK did not load"));
        };
        document.head.append(script);
    }));
}

let cached: { token: string; region: string; until: number } | null = null;
async function token(): Promise<{ token: string; region: string }> {
    if (cached && cached.until > Date.now()) return cached;
    const response = await fetch("/api/jarvis/token");
    const body = (await response.json()) as { token?: string; region?: string; error?: string };
    if (!response.ok || !body.token || !body.region) throw new Error(body.error ?? `token: ${response.status}`);
    cached = { token: body.token, region: body.region, until: Date.now() + 9 * 60_000 };
    return cached;
}

export type Heard = { interim: (text: string) => void; final: (text: string, lang: string) => void; error: (why: string) => void; ready: (by: "Azure" | "Chrome") => void };
export type Ears = { stop: () => Promise<void> };

/** Listen until stopped. Each phrase that ends in a pause comes as one `final`. */
export async function listen(heard: Heard): Promise<Ears> {
    try {
        const speech = await loadSdk();
        const first = await token();
        const config = speech.SpeechConfig.fromAuthorizationToken(first.token, first.region);
        // A pause of 700 ms ends a phrase: the owner pauses to think, but a command is short.
        config.setProperty(speech.PropertyId.Speech_SegmentationSilenceTimeoutMs, "700");
        const recognizer = speech.SpeechRecognizer.FromConfig(config, speech.AutoDetectSourceLanguageConfig.fromLanguages(["en-US", "fr-FR"]), speech.AudioConfig.fromDefaultMicrophoneInput());
        recognizer.recognizing = (_: unknown, event: { result: { text: string } }) => heard.interim(event.result.text);
        recognizer.recognized = (_: unknown, event: { result: { text: string; reason: number } }) => {
            const text = event.result.text?.trim();
            if (!text) return;
            const lang = (speech.AutoDetectSourceLanguageResult.fromResult(event.result)?.language as string | undefined) ?? "en-US";
            heard.final(text, lang);
        };
        recognizer.canceled = (_: unknown, event: { errorDetails?: string }) => {
            if (event.errorDetails) heard.error(`Azure stopped: ${event.errorDetails}`);
        };
        await new Promise<void>((resolve, reject) => recognizer.startContinuousRecognitionAsync(resolve, (why: string) => reject(new Error(why))));
        heard.ready("Azure");
        return {
            stop: () =>
                new Promise<void>((resolve) =>
                    recognizer.stopContinuousRecognitionAsync(
                        () => {
                            recognizer.close();
                            resolve();
                        },
                        () => resolve(),
                    ),
                ),
        };
    } catch (error) {
        console.warn("Jarvis: Azure ears unavailable, using Chrome's:", error);
        return chromeEars(heard);
    }
}

function chromeEars(heard: Heard): Ears {
    type Recognition = { continuous: boolean; interimResults: boolean; lang: string; start: () => void; stop: () => void; onresult: (event: { resultIndex: number; results: ArrayLike<{ isFinal: boolean; 0: { transcript: string } }> }) => void; onerror: (event: { error: string }) => void; onend: () => void };
    const Make = (window as unknown as { webkitSpeechRecognition?: new () => Recognition; SpeechRecognition?: new () => Recognition }).SpeechRecognition ?? (window as unknown as { webkitSpeechRecognition?: new () => Recognition }).webkitSpeechRecognition;
    if (!Make) {
        heard.error("No speech recognition here: run az login for Azure, or use Chrome.");
        return { stop: async () => {} };
    }
    const recognition = new Make();
    let on = true;
    recognition.continuous = true;
    recognition.interimResults = true;
    recognition.lang = navigator.language || "en-US";
    recognition.onresult = (event) => {
        for (let index = event.resultIndex; index < event.results.length; index++) {
            const result = event.results[index];
            if (result.isFinal) heard.final(result[0].transcript.trim(), recognition.lang);
            else heard.interim(result[0].transcript);
        }
    };
    recognition.onerror = (event) => event.error !== "no-speech" && heard.error(`Chrome speech: ${event.error}`);
    recognition.onend = () => on && recognition.start();
    recognition.start();
    heard.ready("Chrome");
    return {
        stop: async () => {
            on = false;
            recognition.stop();
        },
    };
}

export type Voice = { id: string; label: string };
export const voices: Voice[] = [
    { id: "en-US-AvaMultilingualNeural", label: "Ava (English and French)" },
    { id: "en-US-AndrewMultilingualNeural", label: "Andrew (English and French)" },
    { id: "en-GB-OllieMultilingualNeural", label: "Ollie, British (English and French)" },
    { id: "fr-FR-VivienneMultilingualNeural", label: "Vivienne, French (French and English)" },
];

export type Speaking = { started: Promise<number>; done: Promise<void>; stop: () => void };

/** Say a line. `started` resolves with performance.now() when the first sound plays. */
export function speak(line: string, voice: string): Speaking {
    let stop = () => {};
    let markStarted: (time: number) => void = () => {};
    const started = new Promise<number>((resolve) => (markStarted = resolve));
    const done = (async () => {
        try {
            const speech = await loadSdk();
            const { token: value, region } = await token();
            const config = speech.SpeechConfig.fromAuthorizationToken(value, region);
            config.speechSynthesisVoiceName = voice;
            const player = new speech.SpeakerAudioDestination();
            const synthesizer = new speech.SpeechSynthesizer(config, speech.AudioConfig.fromSpeakerOutput(player));
            await new Promise<void>((resolve) => {
                player.onAudioStart = () => markStarted(performance.now());
                player.onAudioEnd = () => resolve();
                stop = () => {
                    player.pause();
                    resolve();
                };
                synthesizer.speakTextAsync(
                    line,
                    () => synthesizer.close(),
                    (why: string) => {
                        console.error("Jarvis: Azure voice failed:", why);
                        synthesizer.close();
                        resolve();
                    },
                );
            });
        } catch (error) {
            console.warn("Jarvis: Azure voice unavailable, using the browser's:", error);
            await new Promise<void>((resolve) => {
                const utterance = new SpeechSynthesisUtterance(line);
                utterance.onstart = () => markStarted(performance.now());
                utterance.onend = () => resolve();
                utterance.onerror = () => resolve();
                stop = () => {
                    speechSynthesis.cancel();
                    resolve();
                };
                speechSynthesis.speak(utterance);
            });
        }
        markStarted(performance.now());
    })();
    return { started, done, stop: () => stop() };
}
