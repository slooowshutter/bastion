"use client";

// Artifacts: the pages an agent makes in a chat (a chart, a diagram, a report, slides). An artifact lives in its
// workspace, so it goes when the workspace is archived, unless the owner saves it: a saved artifact stays in
// Dashboard, Artifacts. That page can also look through every archived workspace and find what was not saved.
// A live page reads Bastion each time it opens (artifact-reads.tsx), a page that calls an API uses a key of the Vault
// (artifact-keys.tsx); both ask through public/artifacts/bastion.js. Made-up data; each page is a real file in
// public/artifacts/, drawn here as it is.

import { useEffect, useLayoutEffect, useRef, useState, useSyncExternalStore, type ReactNode } from "react";
import { createPortal } from "react-dom";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { AppWindow, Bookmark, Check, ChartScatter, ExternalLink, FileText, Maximize2, Presentation, Table2, Workflow, X, type LucideIcon } from "lucide-react";
import { say } from "../data-area/kit";
import { Button, Tag, ease, n, stroke } from "../notion-layout/notion";
import { useThemeLook } from "../variants/theme-explorer";
import { KeysStage } from "./artifact-keys";
import { ReadsPanel, useReadBridge, type Read } from "./artifact-reads";
import { workspaces } from "./data";

export type ArtifactKind = "App" | "Chart" | "Diagram" | "Report" | "Slides" | "Table";

export type Artifact = {
    id: string;
    title: string;
    kind: ArtifactKind;
    /** The page itself, in public/artifacts/. */
    src: string;
    /** The workspace it was made in: an open one (`workspaces` of data.ts), an archived one (below), or "home" for Chief's. */
    workspace: string;
    chat: string;
    made: string;
    versions: number;
    /** Saved before this session, so the Saved list is not empty on a first visit. */
    saved: boolean;
    /** Keys of the Vault the page names, to call an API through Bastion (TODO.md 109, shared/artifact-keys.tsx). */
    keys?: string[];
    /** What a live page reads in Bastion each time it opens (artifact-reads.tsx). The owner can turn each one off. */
    reads?: Read[];
};

export type ArchivedWorkspace = { id: string; title: string; repo: string; archived: string };

export const archivedWorkspaces: ArchivedWorkspace[] = [
    { id: "todo-ideas-plot", title: "Todo.md ideas plot", repo: "bastion", archived: "30 Nov" },
    { id: "voice-bench", title: "Voice bench", repo: "bastion", archived: "27 Nov" },
    { id: "onboarding-emails", title: "Onboarding emails", repo: "fitfight", archived: "26 Nov" },
    { id: "planning-week", title: "Planning week", repo: "bastion", archived: "24 Nov" },
    { id: "dark-mode-tokens", title: "Dark mode tokens", repo: "fitfight", archived: "21 Nov" },
    { id: "readme-pass", title: "README pass", repo: "bastion", archived: "19 Nov" },
];

export const artifacts: Artifact[] = [
    { id: "model-race", title: "Model race", kind: "App", src: "/artifacts/model-race.html", workspace: "tie-break", chat: "Tie-break rule", made: "Today at 2:40 PM", versions: 1, saved: false, keys: ["openrouter"] },
    { id: "tie-break", title: "Tie-break rule, before and after", kind: "Table", src: "/artifacts/tie-break.html", workspace: "tie-break", chat: "Tie-break rule", made: "Today at 2:15 PM", versions: 1, saved: false },
    { id: "fitfight-glance", title: "FitFight at a glance", kind: "Chart", src: "/artifacts/fitfight-glance.html", workspace: "admin-charts", chat: "Charts for the admin page", made: "Today at 11:20 AM", versions: 2, saved: true, reads: ["sql:pg-prod"] },
    { id: "agents-today", title: "Agents today", kind: "Table", src: "/artifacts/agents-today.html", workspace: "home", chat: "Morning check with Chief", made: "29 Nov", versions: 1, saved: true, reads: ["agents"] },
    { id: "review-queue", title: "Waiting for review", kind: "App", src: "/artifacts/review-queue.html", workspace: "home", chat: "What waits for me", made: "26 Nov", versions: 1, saved: true, reads: ["workspaces", "open"] },
    { id: "api-latency", title: "Standings API, before and after the cache", kind: "Report", src: "/artifacts/api-latency.html", workspace: "scaleway", chat: "Cache the standings", made: "27 Nov", versions: 2, saved: true },
    { id: "schema", title: "Fight data, the tables", kind: "Diagram", src: "/artifacts/schema.html", workspace: "admin-charts", chat: "Read the tables", made: "25 Nov", versions: 1, saved: true },
    { id: "idea-map", title: "The idea map", kind: "Chart", src: "/artifacts/idea-map.html", workspace: "todo-ideas-plot", chat: "Todo.md ideas plot", made: "28 Nov", versions: 3, saved: false },
    { id: "voice-cost", title: "Voice agent, cost of a minute", kind: "Chart", src: "/artifacts/voice-cost.html", workspace: "voice-bench", chat: "Bench the voices", made: "27 Nov", versions: 1, saved: false },
    { id: "signup-flow", title: "Sign-up flow", kind: "Diagram", src: "/artifacts/signup-flow.html", workspace: "onboarding-emails", chat: "Magic link emails", made: "25 Nov", versions: 2, saved: true },
    { id: "roadmap", title: "December plan", kind: "Slides", src: "/artifacts/roadmap.html", workspace: "planning-week", chat: "Plan December", made: "24 Nov", versions: 4, saved: true },
];

export const artifactById = new Map(artifacts.map((artifact) => [artifact.id, artifact]));
const archivedById = new Map(archivedWorkspaces.map((workspace) => [workspace.id, workspace]));
const openById = new Map(workspaces.map((workspace) => [workspace.id, workspace]));

/** Where an artifact was made: its workspace's name, and the day it was archived when it was. */
export function placeOf(artifact: Artifact): { title: string; archived?: string } {
    if (artifact.workspace === "home") return { title: "Home" };
    const archived = archivedById.get(artifact.workspace);
    if (archived) return { title: archived.title, archived: archived.archived };
    return { title: openById.get(artifact.workspace)?.title ?? artifact.workspace };
}

export const kindIcons: Record<ArtifactKind, LucideIcon> = { App: AppWindow, Chart: ChartScatter, Diagram: Workflow, Report: FileText, Slides: Presentation, Table: Table2 };

// What is saved, outside React, so the chat, the Dashboard and the viewer agree. Kept in localStorage.
const KEY = "testing-ui.artifacts.saved";
const firstSaved = new Set(artifacts.filter((artifact) => artifact.saved).map((artifact) => artifact.id));
let saved: Set<string> | null = null;
const listeners = new Set<() => void>();
function readSaved(): Set<string> {
    if (saved) return saved;
    const kept = typeof window === "undefined" ? null : window.localStorage.getItem(KEY);
    try {
        saved = kept ? new Set(JSON.parse(kept) as string[]) : firstSaved;
    } catch {
        saved = firstSaved;
    }
    return saved;
}
export function setSaved(id: string, keep: boolean) {
    const next = new Set(readSaved());
    if (keep) next.add(id);
    else next.delete(id);
    saved = next;
    window.localStorage.setItem(KEY, JSON.stringify([...next]));
    listeners.forEach((listener) => listener());
}
export const useSaved = () =>
    useSyncExternalStore(
        (listener) => {
            listeners.add(listener);
            return () => listeners.delete(listener);
        },
        readSaved,
        () => firstSaved,
    );

/**
 * The page of an artifact in the colors of the theme in front: every artifact page reads ?scheme=dark or ?scheme=light
 * (public/artifacts/scheme.js), so a dark theme shows it dark and a light theme light.
 */
function useSchemeSrc(artifact: Artifact): string {
    const { colors } = useThemeLook();
    const hex = colors.window.replace("#", "");
    const [r, g, b] = [0, 2, 4].map((at) => parseInt(hex.slice(at, at + 2), 16) / 255);
    return `${artifact.src}?scheme=${0.2126 * r + 0.7152 * g + 0.0722 * b < 0.5 ? "dark" : "light"}`;
}

/** Opens Dashboard, Artifacts in the dock, when there is a dock. */
function openArtifactsPage() {
    const dock = (window as unknown as { __dock?: { openDashboard: (page: "artifacts") => void } }).__dock;
    dock?.openDashboard("artifacts");
}

/** Save, or Saved with a check. A second click takes it back out of Saved. */
export function SaveButton({ artifact, small = true }: { artifact: Artifact; small?: boolean }) {
    const isSaved = useSaved().has(artifact.id);
    const { archived } = placeOf(artifact);
    const toggle = () => {
        setSaved(artifact.id, !isSaved);
        say(isSaved ? `"${artifact.title}" is no longer saved.` : archived ? `Saved "${artifact.title}" from an archived workspace.` : `Saved. "${artifact.title}" stays in Artifacts after this workspace is archived.`);
    };
    return isSaved ? (
        <Button small={small} tone="ghost" icon={Check} onClick={toggle} aria-pressed title="Saved in Artifacts. Click to stop keeping it.">
            Saved
        </Button>
    ) : (
        <Button small={small} tone="primary" icon={Bookmark} onClick={toggle} aria-pressed={false}>
            Save
        </Button>
    );
}

/** The page itself, drawn at 1280 by 800 and shrunk to its box, so the thumbnail is the real thing. */
export function ArtifactThumb({ artifact, className = "" }: { artifact: Artifact; className?: string }) {
    const box = useRef<HTMLDivElement>(null);
    const frame = useRef<HTMLIFrameElement>(null);
    const src = useSchemeSrc(artifact);
    useReadBridge(artifact, frame, src, true);
    const [scale, setScale] = useState(0);
    useLayoutEffect(() => {
        const element = box.current;
        if (!element) return;
        const fit = () => setScale(element.clientWidth / 1280);
        fit();
        const watch = new ResizeObserver(fit);
        watch.observe(element);
        return () => watch.disconnect();
    }, []);
    return (
        <div ref={box} className={`relative aspect-[16/10] w-full overflow-hidden ${className}`} style={{ background: n.window }}>
            {scale ? (
                <iframe
                    ref={frame}
                    src={src}
                    title={artifact.title}
                    aria-hidden
                    tabIndex={-1}
                    loading="lazy"
                    sandbox="allow-scripts"
                    className="pointer-events-none absolute left-0 top-0 origin-top-left border-0"
                    style={{ width: 1280, height: 800, transform: `scale(${scale})` }}
                />
            ) : null}
        </div>
    );
}

/** An artifact over the whole window: the page at full size, with where it came from, Save, a new tab and Close. */
export function ArtifactViewer({ artifact, onClose }: { artifact: Artifact | null; onClose: () => void }) {
    const reduce = useReducedMotion();
    const close = useRef<HTMLButtonElement>(null);
    // The latest onClose, so a parent that passes a new function on every render does not move the focus again.
    const closeWith = useRef(onClose);
    closeWith.current = onClose;
    useEffect(() => {
        if (!artifact) return;
        close.current?.focus();
        const onKey = (event: KeyboardEvent) => {
            if (event.key === "Escape") closeWith.current();
        };
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [artifact]);
    if (typeof document === "undefined") return null;
    return createPortal(
        <AnimatePresence>
            {artifact ? (
                <motion.div
                    key={artifact.id}
                    role="dialog"
                    aria-modal
                    aria-label={artifact.title}
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    exit={{ opacity: 0 }}
                    transition={{ duration: reduce ? 0 : 0.16, ease }}
                    className="fixed inset-0 z-[300] flex flex-col font-system text-[13px]"
                    style={{ background: "color-mix(in srgb, var(--theme-window, #161615) 94%, transparent)", backdropFilter: "blur(8px)", color: n.text }}
                >
                    <ViewerHeader artifact={artifact} closeRef={close} onClose={onClose} />
                    <motion.div initial={{ opacity: 0, scale: reduce ? 1 : 0.985 }} animate={{ opacity: 1, scale: 1 }} transition={{ duration: reduce ? 0 : 0.22, ease }} className="min-h-0 flex-1 px-5 pb-5">
                        <ViewerFrame artifact={artifact} />
                    </motion.div>
                </motion.div>
            ) : null}
        </AnimatePresence>,
        document.body,
    );
}

/** The page at full size, in the theme's colors, with what it reads beside it and the ask of its keys around it. */
function ViewerFrame({ artifact }: { artifact: Artifact }) {
    const src = useSchemeSrc(artifact);
    const frame = useRef<HTMLIFrameElement>(null);
    const reads = useReadBridge(artifact, frame, src);
    const page = artifact.keys?.length ? (
        <KeysStage artifact={artifact} src={src} frame={frame} />
    ) : (
        <iframe ref={frame} src={src} title={artifact.title} sandbox="allow-scripts" className="size-full rounded-[12px] border-0" style={{ background: n.window, boxShadow: `0 0 0 1px ${n.line}, 0 30px 80px -40px rgba(0,0,0,0.6)` }} />
    );
    if (!artifact.reads?.length) return page;
    return (
        <div className="flex size-full gap-3">
            <div className="min-w-0 flex-1">{page}</div>
            <ReadsPanel state={reads} />
        </div>
    );
}

function ViewerHeader({ artifact, closeRef, onClose }: { artifact: Artifact; closeRef: React.RefObject<HTMLButtonElement | null>; onClose: () => void }) {
    const Icon = kindIcons[artifact.kind];
    const place = placeOf(artifact);
    return (
        <header className="flex h-14 shrink-0 items-center gap-3 px-5">
            <Icon size={17} strokeWidth={stroke} style={{ color: n.soft }} aria-hidden />
            <div className="min-w-0">
                <h2 className="truncate text-[14.5px] font-semibold tracking-[-0.01em]">{artifact.title}</h2>
                <p className="flex items-center gap-2 truncate text-[12.5px]" style={{ color: n.soft }}>
                    From {place.title}, in {artifact.chat}
                    {place.archived ? <Tag>Archived {place.archived}</Tag> : null}
                </p>
            </div>
            <span className="ml-auto hidden text-[12.5px] tabular-nums sm:block" style={{ color: n.faint }}>
                {artifact.versions === 1 ? "1 version" : `${artifact.versions} versions`}
            </span>
            <SaveButton artifact={artifact} />
            <a href={artifact.src} target="_blank" rel="noreferrer" aria-label="Open in a new tab" title="Open in a new tab" className="flex size-8 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                <ExternalLink size={16} strokeWidth={stroke} aria-hidden />
            </a>
            <button ref={closeRef} type="button" onClick={onClose} aria-label="Close" title="Close (Esc)" className="flex size-8 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ color: n.soft }}>
                <X size={17} strokeWidth={stroke} aria-hidden />
            </button>
        </header>
    );
}

/** How tall a page is in a chat: as tall as it is, within these bounds. A longer page scrolls inside. */
const INLINE = { first: 420, min: 200, max: 560 };

/** The page live in the chat, at the chat's width: it is clicked, typed in and scrolled where it is, with no need to open it. */
function ArtifactInline({ artifact }: { artifact: Artifact }) {
    const src = useSchemeSrc(artifact);
    const frame = useRef<HTMLIFrameElement>(null);
    useReadBridge(artifact, frame, src);
    const [height, setHeight] = useState(INLINE.first);
    useEffect(() => {
        const onMessage = (event: MessageEvent) => {
            // Only the page in this frame speaks here; its origin is "null", so the window itself is the proof.
            if (!frame.current || event.source !== frame.current.contentWindow) return;
            const data = event.data as { type?: string; height?: unknown };
            if (data?.type === "bastion.size" && typeof data.height === "number") setHeight(Math.min(INLINE.max, Math.max(INLINE.min, data.height)));
        };
        window.addEventListener("message", onMessage);
        return () => window.removeEventListener("message", onMessage);
    }, []);
    return (
        <div style={{ height, background: n.window }}>
            {artifact.keys?.length ? (
                <KeysStage artifact={artifact} src={src} frame={frame} inline />
            ) : (
                <iframe ref={frame} src={src} title={artifact.title} loading="lazy" sandbox="allow-scripts" className="block size-full border-0" style={{ background: n.window }} />
            )}
        </div>
    );
}

/**
 * An artifact in a chat: the page itself, live, then its name, Full screen and Save. It says plainly what happens
 * without Save: the artifact goes with the workspace. Both chat layouts (Classic and Notion) show this same card.
 */
export function ArtifactCard({ id }: { id: string }) {
    const artifact = artifactById.get(id);
    const isSaved = useSaved().has(id);
    const [open, setOpen] = useState(false);
    if (!artifact) return null;
    const Icon = kindIcons[artifact.kind];
    let note: ReactNode = "Not saved. It goes when this workspace is archived.";
    if (isSaved)
        note = (
            <>
                Saved in{" "}
                <button type="button" onClick={openArtifactsPage} className="rounded-sm underline decoration-1 underline-offset-[3px] transition-colors duration-100 hover:text-[var(--theme-text)]" style={{ textDecorationColor: "color-mix(in srgb, var(--theme-soft) 45%, transparent)" }}>
                    Artifacts
                </button>
                , even after this workspace is archived.
            </>
        );
    return (
        <div data-demo="chat-artifact" data-artifact={artifact.id} className="w-full overflow-hidden rounded-[12px]" style={{ background: n.raised, boxShadow: `0 0 0 1px ${n.line}` }}>
            <ArtifactInline artifact={artifact} />
            <div className="flex items-center gap-3 py-2.5 pl-3.5 pr-2.5" style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                <Icon size={16} strokeWidth={stroke} className="shrink-0" style={{ color: n.soft }} aria-hidden />
                <div className="min-w-0 flex-1">
                    <p className="truncate text-[13.5px] font-medium" style={{ color: n.text }}>
                        {artifact.title}
                    </p>
                    <p className="text-[12.5px] leading-[1.4]" style={{ color: n.soft }}>
                        {note}
                    </p>
                </div>
                <Button small tone="ghost" icon={Maximize2} onClick={() => setOpen(true)} aria-label={`Open ${artifact.title} in full screen`}>
                    Full screen
                </Button>
                <SaveButton artifact={artifact} />
            </div>
            <ArtifactViewer artifact={open ? artifact : null} onClose={() => setOpen(false)} />
        </div>
    );
}
