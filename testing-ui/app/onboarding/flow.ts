"use client";

// The state of the setup, shared by the three variants. A preset is a moment of the flow that a URL can open
// (`?s=waiting`), so every picture is taken on a state, never on a replay of clicks. The actions make the
// prototype walk: the engine's real answers (a pairing allowed, a login done) are faked with a short wait.

import { useCallback, useEffect, useRef, useState } from "react";
import { codeAlphabet, codeLength, homeMac, repos, sampleCode, thisMac, type StepId, type ToolId, type ToolState } from "./content";

export type Screen = "welcome" | "where" | "code" | "waiting" | "paired" | "tools" | "project";
export type Flow = {
    screen: Screen;
    runOn: "this" | "home";
    /** The tailnet Mac picked on the code screen. */
    peer: string;
    /** The code as typed, without dashes. */
    code: string;
    tools: Record<ToolId, ToolState>;
    /** The repository picked, by id, or null. */
    repo: string | null;
    clone: string;
};

export const presets = [
    { id: "welcome", name: "1. Welcome", note: "The first screen" },
    { id: "where", name: "2. Where agents run", note: "This Mac, or the home Mac" },
    { id: "code", name: "2. Pairing: the code", note: "Typed from the other Mac" },
    { id: "waiting", name: "2. Pairing: waiting", note: "Allow on the other Mac" },
    { id: "paired", name: "2. Pairing: paired", note: "Connected" },
    { id: "tools", name: "3. Tools: three states", note: "Logged in, not logged in, not found" },
    { id: "ready", name: "3. Tools: ready", note: "Every tool logged in" },
    { id: "project", name: "4. First project", note: "Open a folder or clone" },
    { id: "chosen", name: "4. Folder chosen", note: "Then the tour" },
] as const;
export type PresetId = (typeof presets)[number]["id"];

const mixed: Record<ToolId, ToolState> = { claude: "ready", codex: "signed-out", gh: "missing" };
const allReady: Record<ToolId, ToolState> = { claude: "ready", codex: "ready", gh: "ready" };

export function flowAt(preset: PresetId): Flow {
    const base: Flow = { screen: "welcome", runOn: "home", peer: "home-mac", code: "", tools: mixed, repo: null, clone: "" };
    switch (preset) {
        case "welcome":
            return base;
        case "where":
            return { ...base, screen: "where" };
        case "code":
            return { ...base, screen: "code", code: sampleCode };
        case "waiting":
            return { ...base, screen: "waiting", code: sampleCode };
        case "paired":
            return { ...base, screen: "paired", code: sampleCode };
        case "tools":
            return { ...base, screen: "tools" };
        case "ready":
            return { ...base, screen: "tools", tools: allReady };
        case "project":
            return { ...base, screen: "project", tools: allReady };
        case "chosen":
            return { ...base, screen: "project", tools: allReady, repo: repos[0].id };
    }
}

export const stepOf = (screen: Screen): StepId => (screen === "welcome" ? "welcome" : screen === "tools" ? "tools" : screen === "project" ? "project" : "where");

/** The Mac whose tools and folders the next steps show. */
export const macName = (flow: Flow) => (flow.runOn === "home" ? homeMac.name : thisMac.name);
export const toolsReady = (flow: Flow) => flow.tools.gh === "ready" && (flow.tools.claude === "ready" || flow.tools.codex === "ready");
export const everyToolReady = (flow: Flow) => Object.values(flow.tools).every((state) => state === "ready");

export type Actions = ReturnType<typeof useFlow>["act"];

/** The flow, from a preset, with the actions of every screen. `onScreen` hears each move, so the page can keep the URL in step. */
export function useFlow(preset: PresetId) {
    const [flow, setFlow] = useState<Flow>(() => flowAt(preset));
    const timers = useRef<number[]>([]);
    // Each wait that fakes the engine is dropped when the owner moves on, so a late answer never lands on another screen.
    const later = useCallback((ms: number, change: (now: Flow) => Flow) => {
        timers.current.push(window.setTimeout(() => setFlow(change), ms));
    }, []);
    useEffect(() => () => timers.current.forEach((timer) => window.clearTimeout(timer)), []);
    useEffect(() => {
        timers.current.forEach((timer) => window.clearTimeout(timer));
        timers.current = [];
        setFlow(flowAt(preset));
    }, [preset]);

    const go = (screen: Screen) => setFlow((now) => ({ ...now, screen }));
    const act = {
        go,
        start: () => go("where"),
        pick: (runOn: Flow["runOn"]) => setFlow((now) => ({ ...now, runOn })),
        fromWhere: () => setFlow((now) => ({ ...now, screen: now.runOn === "home" ? "code" : "tools" })),
        peer: (peer: string) => setFlow((now) => ({ ...now, peer })),
        type: (text: string) => setFlow((now) => ({ ...now, code: text.toUpperCase().replace(codeAlphabet, "").slice(0, codeLength) })),
        connect: () => {
            go("waiting");
            // The owner clicks Allow on the other Mac. In this prototype it comes by itself.
            later(4200, (now) => (now.screen === "waiting" ? { ...now, screen: "paired" } : now));
        },
        cancelPairing: () => setFlow((now) => ({ ...now, screen: "code", code: "" })),
        tool: (id: ToolId) => {
            const before = flow.tools[id];
            if (before === "ready" || before === "working") return;
            setFlow((now) => ({ ...now, tools: { ...now.tools, [id]: "working" } }));
            // An install ends on a tool that still needs its login; a login ends on a tool that is ready.
            later(2400, (now) => ({ ...now, tools: { ...now.tools, [id]: before === "missing" && id !== "claude" ? "signed-out" : "ready" } }));
        },
        checkAgain: () => setFlow((now) => ({ ...now })),
        repo: (repo: string | null) => setFlow((now) => ({ ...now, repo })),
        typeClone: (clone: string) => setFlow((now) => ({ ...now, clone })),
        cloneRepo: () => setFlow((now) => ({ ...now, repo: repos[0].id })),
        back: () =>
            setFlow((now) => {
                const order: Record<Screen, Screen> = { welcome: "welcome", where: "welcome", code: "where", waiting: "code", paired: "where", tools: now.runOn === "home" ? "paired" : "where", project: "tools" };
                return { ...now, screen: order[now.screen] };
            }),
    };
    return { flow, act };
}
