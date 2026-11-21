"use client";

// Variant 2, "Get started": the setup is the first tab of the dock, in the real window.
// From VS Code's walkthroughs: a checklist on the left that ticks what is done and opens the step in front,
// and the thing itself on the right. The tab stays until it is closed, so a skipped step waits there.
// From Conductor: the tools are checked on the Mac itself, each with its state and the one thing to do.
// The tour then adds its panels beside this tab: the window grows from one tab, as the owner asked.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check, Plus, RefreshCw, Search, Settings, X } from "lucide-react";
import type { ReactNode } from "react";
import { AgentMark } from "../landing/parts";
import { useThemeLook } from "../variants/theme-explorer";
import { copy, repos, steps, tools, type StepId } from "./content";
import { everyToolReady, macName, stepOf, toolsReady, type Actions, type Flow } from "./flow";
import { AllowReplica, Button, ChosenProject, CodeEntry, Lights, MacChoice, MiniWindow, NeverCopied, PairedCard, ProjectPicker, Spinner, ToolList, TourLine, ease, o, stroke } from "./parts";

export default function Checklist({ flow, act }: { flow: Flow; act: Actions }) {
    const { split, gap } = useThemeLook();
    const lines = split === "line";
    return (
        <div className="flex h-full flex-col">
            <header className="relative flex h-11 shrink-0 items-center gap-3 pl-5 pr-3">
                <Lights />
                <h1 className="ml-3 text-[14px] font-semibold tracking-[-0.01em]" style={{ color: o.text }}>
                    Pitwall
                </h1>
                <span className="absolute left-1/2 top-1/2 flex h-7 w-[min(400px,30vw)] -translate-x-1/2 -translate-y-1/2 items-center gap-2 rounded-lg pl-2.5 pr-1.5 text-[12.5px]" style={{ background: o.tint, color: o.mute }}>
                    <Search size={13} strokeWidth={stroke} className="shrink-0" />
                    <span className="min-w-0 flex-1 truncate">Search files, commands and settings</span>
                    <kbd className="flex h-5 items-center rounded-[5px] px-1.5 font-system text-[11.5px]" style={{ background: o.tint, color: o.soft }}>
                        {"⌘"}P
                    </kbd>
                </span>
                <button type="button" aria-label="Settings" className="ml-auto flex size-7 items-center justify-center rounded-lg transition-colors duration-150 hover:bg-[var(--theme-tint)]" style={{ color: o.mute }}>
                    <Settings size={15} strokeWidth={stroke} />
                </button>
            </header>
            <div className="min-h-0 flex-1" style={lines ? { borderTop: `1px solid ${o.line}` } : { padding: `0 ${gap}px ${gap}px` }}>
                <section
                    className="flex h-full flex-col overflow-hidden"
                    style={{ borderRadius: "var(--theme-panel-radius, 14px)", background: o.frame, boxShadow: lines ? "none" : "inset 0 0 0 1px rgba(255,255,255,0.045)" }}
                >
                    <TabBar />
                    <div className="grid min-h-0 flex-1 grid-cols-[minmax(380px,420px)_1fr]" style={{ background: o.work }}>
                        <Steps flow={flow} act={act} />
                        <Media flow={flow} act={act} />
                    </div>
                </section>
            </div>
        </div>
    );
}

/** One tab, "Get started", drawn with the theme's own tab: its height, corners, fill and edge. */
function TabBar() {
    const block = "min(var(--theme-tab-margin-block, 8px), calc((var(--theme-tab-bar, 44px) - 25px) / 2))";
    return (
        <div className="flex shrink-0 items-stretch gap-1 px-[var(--theme-tab-margin-inline,1px)]" style={{ height: "var(--theme-tab-bar, 44px)", boxShadow: "inset 0 -1px var(--theme-tab-line, var(--theme-line))" }}>
            <div
                className="flex items-center gap-2 pl-3 pr-1.5 text-[13px]"
                style={{
                    marginTop: block,
                    marginBottom: `calc(${block} + 1px)`,
                    marginLeft: "var(--theme-tab-margin-inline, 1px)",
                    borderRadius: "var(--theme-tab-radius, 8px)",
                    background: "var(--theme-tab-active, var(--theme-press))",
                    boxShadow: "var(--theme-tab-shadow, none)",
                    color: o.text,
                }}
            >
                <AgentMark seed="pitwall" size={15} tile={false} />
                Get started
                <span className="ml-1 flex size-5 items-center justify-center rounded-[5px]" style={{ color: o.mute }} aria-hidden>
                    <X size={13} strokeWidth={stroke} />
                </span>
            </div>
            <span className="flex items-center px-1.5" style={{ color: o.faint }} aria-hidden>
                <Plus size={15} strokeWidth={stroke} />
            </span>
        </div>
    );
}

const summary = (id: StepId, flow: Flow): string | undefined => {
    if (id === "where") return macName(flow);
    if (id === "tools") return `${tools.filter((tool) => flow.tools[tool.id] === "ready").length} of ${tools.length} ready`;
    if (id === "project") return repos.find((repo) => repo.id === flow.repo)?.name;
    return undefined;
};

function Steps({ flow, act }: { flow: Flow; act: Actions }) {
    const at = steps.findIndex((step) => step.id === stepOf(flow.screen));
    const finished = flow.screen === "project" && flow.repo !== null;
    const doneCount = finished ? steps.length : at;
    const reduce = useReducedMotion();
    return (
        <div className="flex min-h-0 flex-col overflow-y-auto px-8 pb-7 pt-9" style={{ boxShadow: `inset -1px 0 0 ${o.line}` }}>
            <h2 className="text-[22px] font-semibold leading-7 tracking-[-0.015em]" style={{ color: o.text }}>
                Set up Pitwall
            </h2>
            <p className="mt-1 text-[13.5px]" style={{ color: o.mute }}>
                {copy.welcome.length}
            </p>
            <div className="mt-5 flex items-center gap-3">
                <span className="relative h-[4px] flex-1 overflow-hidden rounded-full" style={{ background: "color-mix(in srgb, var(--theme-text) 9%, transparent)" }}>
                    <motion.span className="absolute inset-y-0 left-0 rounded-full" style={{ background: o.accent }} initial={false} animate={{ width: `${(doneCount / steps.length) * 100}%` }} transition={{ duration: reduce ? 0 : 0.3, ease }} />
                </span>
                <span className="text-[12px] tabular-nums" style={{ color: o.mute }}>
                    {doneCount} of {steps.length} done
                </span>
            </div>
            <ol className="mt-6 flex flex-col gap-1">
                {steps.map((step, index) => {
                    const done = index < at || finished;
                    const now = index === at && !finished;
                    if (now)
                        return (
                            <li key={step.id} aria-current="step" className="rounded-[12px] px-3.5 pb-4 pt-3" style={{ background: o.tint }}>
                                <Current flow={flow} act={act} label={step.label} />
                            </li>
                        );
                    return (
                        <li key={step.id}>
                            <button
                                type="button"
                                disabled={!done}
                                onClick={() => act.go(step.id === "where" ? (flow.runOn === "home" ? "paired" : "where") : step.id)}
                                className="flex h-11 w-full items-center gap-3 rounded-[10px] px-3.5 text-left text-[14px] transition-colors duration-150 enabled:hover:bg-[var(--theme-tint)]"
                                style={{ color: done ? o.soft : o.mute }}
                            >
                                <Mark state={done ? "done" : "todo"} />
                                <span className="flex-1">{step.label}</span>
                                {done && summary(step.id, flow) ? (
                                    <span className="text-[12.5px]" style={{ color: o.mute }}>
                                        {summary(step.id, flow)}
                                    </span>
                                ) : null}
                            </button>
                        </li>
                    );
                })}
            </ol>
            {finished ? (
                <div className="mt-3 rounded-[12px] px-3.5 pb-4 pt-3.5" style={{ background: o.tint }}>
                    <TourLine framed={false} />
                    <div className="mt-4 flex items-center gap-2 pl-[48px]">
                        <Button kind="primary">{copy.tour.start}</Button>
                        <Button kind="quiet">{copy.tour.skip}</Button>
                    </div>
                </div>
            ) : (
                <div className="mt-3 px-3.5 opacity-50">
                    <TourLine framed={false} />
                </div>
            )}
            <p className="mt-auto text-pretty pt-6 text-[12.5px] leading-[1.5]" style={{ color: o.mute }}>
                This tab stays until you close it. It comes back from the Help menu.
            </p>
        </div>
    );
}

function Mark({ state }: { state: "done" | "now" | "todo" }) {
    if (state === "done")
        return (
            <span className="flex size-[18px] shrink-0 items-center justify-center rounded-full" style={{ background: "color-mix(in srgb, var(--theme-text) 14%, transparent)", color: o.text }}>
                <Check size={11} strokeWidth={2.6} />
            </span>
        );
    if (state === "now") return <span className="size-[18px] shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 2px ${o.accent}` }} />;
    return <span className="size-[18px] shrink-0 rounded-full" style={{ boxShadow: `inset 0 0 0 1.5px color-mix(in srgb, var(--theme-text) 20%, transparent)` }} />;
}

/** The step in front, open: what it is, where it stands, and its buttons. */
function Current({ flow, act, label }: { flow: Flow; act: Actions; label: string }) {
    const text = (() => {
        switch (flow.screen) {
            case "welcome":
                return { body: copy.welcome.body };
            case "where":
                return { body: copy.where.body };
            case "code":
                return { body: copy.code.body };
            case "waiting":
                return { body: copy.waiting.body };
            case "paired":
                return { body: copy.paired.body };
            case "tools":
                return { body: copy.tools.body };
            case "project":
                return { body: flow.repo ? copy.project.chosenBody(repos.find((repo) => repo.id === flow.repo)?.name ?? repos[0].name, macName(flow)) : copy.project.body };
        }
    })();
    const actions: ReactNode = (() => {
        switch (flow.screen) {
            case "welcome":
                return (
                    <Button kind="primary" onClick={act.start}>
                        {copy.welcome.start}
                    </Button>
                );
            case "where":
                return (
                    <Button kind="primary" onClick={act.fromWhere}>
                        {copy.nav.next}
                    </Button>
                );
            case "code":
                return (
                    <>
                        <Button kind="primary" onClick={act.connect} disabled={flow.code.length < 12}>
                            {copy.code.connect}
                        </Button>
                        <Button kind="quiet" onClick={act.back}>
                            {copy.nav.back}
                        </Button>
                    </>
                );
            case "waiting":
                return <Button onClick={act.cancelPairing}>{copy.waiting.cancel}</Button>;
            case "paired":
                return (
                    <Button kind="primary" onClick={() => act.go("tools")}>
                        {copy.nav.next}
                    </Button>
                );
            case "tools":
                return (
                    <>
                        <Button kind="primary" onClick={() => act.go("project")} disabled={!toolsReady(flow)}>
                            {copy.nav.next}
                        </Button>
                        {toolsReady(flow) ? null : (
                            <Button kind="quiet" onClick={() => act.go("project")}>
                                {copy.nav.skip}
                            </Button>
                        )}
                    </>
                );
            case "project":
                return <Button kind="quiet">{copy.nav.skip}</Button>;
        }
    })();
    return (
        <>
            <div className="flex items-center gap-3">
                <Mark state="now" />
                <span className="text-[14.5px] font-medium" style={{ color: o.text }}>
                    {label}
                </span>
            </div>
            <div className="pl-[30px]">
                <p className="mt-2 text-pretty text-[13.5px] leading-[1.55]" style={{ color: o.soft }}>
                    {text.body}
                </p>
                <div className="mt-4 flex items-center gap-2">{actions}</div>
            </div>
        </>
    );
}

type Head = { title: string; aside?: ReactNode };

function headOf(flow: Flow, act: Actions): Head {
    const quiet = (text: string) => (
        <span className="text-[12.5px]" style={{ color: o.mute }}>
            {text}
        </span>
    );
    switch (flow.screen) {
        case "welcome":
            return { title: "Your window after the tour", aside: quiet("Every panel is a tab you can move") };
        case "where":
            return { title: copy.where.title, aside: quiet(copy.where.later) };
        case "code":
            return { title: copy.code.title };
        case "waiting":
            return {
                title: copy.waiting.title,
                aside: (
                    <span className="flex items-center gap-2 text-[12.5px] tabular-nums" style={{ color: o.mute }}>
                        <Spinner size={12} />
                        {copy.waiting.left}
                    </span>
                ),
            };
        case "paired":
            return { title: copy.paired.title };
        case "tools":
            return {
                title: everyToolReady(flow) ? copy.tools.readyTitle : copy.tools.title(macName(flow)),
                aside: (
                    <button type="button" onClick={act.checkAgain} className="flex items-center gap-1.5 rounded-md px-1.5 py-0.5 text-[12.5px] transition-colors duration-150 hover:bg-[var(--theme-tint)] hover:text-[var(--theme-text)]" style={{ color: o.mute }}>
                        <RefreshCw size={12} strokeWidth={stroke} />
                        Checked just now
                    </button>
                ),
            };
        case "project":
            return flow.repo ? { title: copy.project.chosenTitle } : { title: copy.project.title };
    }
}

/** The right side: the real thing of the step, as a page of the tab, from the top. */
function Media({ flow, act }: { flow: Flow; act: Actions }) {
    const reduce = useReducedMotion();
    const key = flow.screen + (flow.repo ? "-chosen" : "") + (flow.screen === "tools" && everyToolReady(flow) ? "-ready" : "");
    const head = headOf(flow, act);
    return (
        <div className="min-h-0 overflow-y-auto">
            <AnimatePresence mode="wait" initial={false}>
                <motion.div
                    key={key}
                    initial={{ opacity: 0, y: reduce ? 0 : 6 }}
                    animate={{ opacity: 1, y: 0 }}
                    exit={{ opacity: 0 }}
                    transition={{ duration: reduce ? 0 : 0.18, ease }}
                    className={`mx-auto w-full px-12 pb-12 pt-10 ${flow.screen === "welcome" ? "max-w-[820px]" : "max-w-[700px]"}`}
                >
                    <div className="mb-6 flex items-center justify-between gap-6">
                        <h3 className="text-[17px] font-medium tracking-[-0.01em]" style={{ color: o.text }}>
                            {head.title}
                        </h3>
                        {head.aside}
                    </div>
                    <MediaBody flow={flow} act={act} />
                </motion.div>
            </AnimatePresence>
        </div>
    );
}

function MediaBody({ flow, act }: { flow: Flow; act: Actions }) {
    switch (flow.screen) {
        case "welcome":
            return <MiniWindow />;
        case "where":
            return <MacChoice flow={flow} act={act} />;
        case "code":
            return <CodeEntry flow={flow} act={act} autoFocus />;
        case "waiting":
            return <AllowReplica />;
        case "paired":
            return <PairedCard />;
        case "tools":
            return (
                <div className="flex flex-col gap-3">
                    <ToolList flow={flow} act={act} />
                    <NeverCopied flow={flow} />
                </div>
            );
        case "project":
            return flow.repo ? <ChosenProject flow={flow} act={act} /> : <ProjectPicker flow={flow} act={act} />;
    }
}
