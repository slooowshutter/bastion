"use client";

// Variant 1, "Sheet": one quiet column in the middle of the empty window, one question at a time.
// From Linear: a title, one plain sentence, the one thing to do, and a way to do it later. From Raycast: you do
// the real thing on the screen (type the code, log in, pick the folder), you do not read about it.
// The steps are named at the foot of the window, so the owner always knows how much is left.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { Check } from "lucide-react";
import type { ReactNode } from "react";
import { AgentMark } from "../landing/parts";
import { copy, repos, steps } from "./content";
import { everyToolReady, macName, stepOf, toolsReady, type Actions, type Flow } from "./flow";
import { AllowReplica, Button, ChosenProject, CodeEntry, Lights, MacChoice, NeverCopied, PairedCard, Points, ProjectPicker, Spinner, ToolList, TourLine, ease, o } from "./parts";

export default function Sheet({ flow, act }: { flow: Flow; act: Actions }) {
    const reduce = useReducedMotion();
    return (
        <div className="relative flex h-full flex-col">
            <header className="flex h-11 shrink-0 items-center pl-5">
                <Lights />
            </header>
            <main className="flex min-h-0 flex-1 items-center justify-center pb-[72px]">
                <AnimatePresence mode="wait" initial={false}>
                    <motion.div
                        key={flow.screen + (flow.repo ? "-chosen" : "")}
                        initial={{ opacity: 0, y: reduce ? 0 : 8 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, y: reduce ? 0 : -6 }}
                        transition={{ duration: reduce ? 0 : 0.18, ease }}
                        className="w-[560px]"
                    >
                        <Screen flow={flow} act={act} />
                    </motion.div>
                </AnimatePresence>
            </main>
            <StepBar flow={flow} />
        </div>
    );
}

const repoName = (flow: Flow) => repos.find((repo) => repo.id === flow.repo)?.name ?? repos[0].name;

function Head({ title, body, mark = false }: { title: string; body: string; mark?: boolean }) {
    return (
        <div className="flex flex-col items-center text-center">
            {mark ? <AgentMark seed="pitwall" size={60} className="mb-6" /> : null}
            <h1 className="text-[28px] font-semibold leading-[1.15] tracking-[-0.02em]" style={{ color: o.text }}>
                {title}
            </h1>
            <p className="mt-3 max-w-[480px] text-balance text-[15px] leading-[1.55]" style={{ color: o.soft }}>
                {body}
            </p>
        </div>
    );
}

function Foot({ left, children }: { left?: ReactNode; children?: ReactNode }) {
    return (
        <div className="mt-8 flex min-h-9 items-center gap-2">
            <div className="flex min-w-0 flex-1 items-center">{left}</div>
            {children}
        </div>
    );
}

function Screen({ flow, act }: { flow: Flow; act: Actions }) {
    const back = (
        <Button kind="quiet" onClick={act.back} className="-ml-3">
            {copy.nav.back}
        </Button>
    );
    switch (flow.screen) {
        case "welcome":
            return (
                <>
                    <Head mark title={copy.welcome.title} body={copy.welcome.body} />
                    <div className="mt-8">
                        <Points />
                    </div>
                    <Foot
                        left={
                            <span className="text-[13px]" style={{ color: o.mute }}>
                                {copy.welcome.length}
                            </span>
                        }
                    >
                        <Button kind="primary" onClick={act.start}>
                            {copy.welcome.start}
                        </Button>
                    </Foot>
                </>
            );
        case "where":
            return (
                <>
                    <Head title={copy.where.title} body={copy.where.body} />
                    <div className="mt-8">
                        <MacChoice flow={flow} act={act} />
                    </div>
                    <Foot left={back}>
                        <span className="mr-2 text-[12.5px]" style={{ color: o.mute }}>
                            {copy.where.later}
                        </span>
                        <Button kind="primary" onClick={act.fromWhere}>
                            {copy.nav.next}
                        </Button>
                    </Foot>
                </>
            );
        case "code":
            return (
                <>
                    <Head title={copy.code.title} body={copy.code.body} />
                    <div className="mt-8">
                        <CodeEntry flow={flow} act={act} autoFocus />
                    </div>
                    <Foot left={back}>
                        <Button kind="primary" onClick={act.connect} disabled={flow.code.length < 12}>
                            {copy.code.connect}
                        </Button>
                    </Foot>
                </>
            );
        case "waiting":
            return (
                <>
                    <Head title={copy.waiting.title} body={copy.waiting.body} />
                    <div className="mt-8">
                        <AllowReplica />
                    </div>
                    <Foot
                        left={
                            <span className="flex items-center gap-2.5 text-[13px] tabular-nums" style={{ color: o.soft }}>
                                <Spinner size={14} />
                                {copy.waiting.left}
                            </span>
                        }
                    >
                        <Button onClick={act.cancelPairing}>{copy.waiting.cancel}</Button>
                    </Foot>
                </>
            );
        case "paired":
            return (
                <>
                    <Head title={copy.paired.title} body={copy.paired.body} />
                    <div className="mt-8">
                        <PairedCard />
                    </div>
                    <Foot left={back}>
                        <Button kind="primary" onClick={() => act.go("tools")}>
                            {copy.nav.next}
                        </Button>
                    </Foot>
                </>
            );
        case "tools": {
            const ready = everyToolReady(flow);
            return (
                <>
                    <Head title={ready ? copy.tools.readyTitle : copy.tools.title(macName(flow))} body={copy.tools.body} />
                    <div className="mt-8 flex flex-col gap-3">
                        <ToolList flow={flow} act={act} />
                        <NeverCopied flow={flow} />
                    </div>
                    <Foot left={back}>
                        {toolsReady(flow) ? null : (
                            <Button kind="quiet" onClick={() => act.go("project")}>
                                {copy.nav.skip}
                            </Button>
                        )}
                        <Button kind="primary" onClick={() => act.go("project")} disabled={!toolsReady(flow)}>
                            {copy.nav.next}
                        </Button>
                    </Foot>
                </>
            );
        }
        case "project":
            if (flow.repo)
                return (
                    <>
                        <Head title={copy.project.chosenTitle} body={copy.project.chosenBody(repoName(flow), macName(flow))} />
                        <div className="mt-8 flex flex-col gap-3">
                            <ChosenProject flow={flow} act={act} />
                            <TourLine />
                        </div>
                        <Foot left={back}>
                            <Button kind="quiet">{copy.tour.skip}</Button>
                            <Button kind="primary">{copy.tour.start}</Button>
                        </Foot>
                    </>
                );
            return (
                <>
                    <Head title={copy.project.title} body={copy.project.body} />
                    <div className="mt-8">
                        <ProjectPicker flow={flow} act={act} />
                    </div>
                    <Foot left={back}>
                        <Button kind="quiet">{copy.nav.skip}</Button>
                    </Foot>
                </>
            );
    }
}

/** The four steps at the foot of the window: done ones ticked, the one in front lit, the rest quiet. */
function StepBar({ flow }: { flow: Flow }) {
    const at = steps.findIndex((step) => step.id === stepOf(flow.screen));
    return (
        <nav aria-label="Setup steps" className="absolute inset-x-0 bottom-7 flex justify-center">
            <ol className="flex items-center gap-7 text-[12.5px]">
                {steps.map((step, index) => {
                    const done = index < at;
                    const now = index === at;
                    return (
                        <li key={step.id} aria-current={now ? "step" : undefined} className="flex items-center gap-2" style={{ color: now ? o.text : done ? o.soft : o.faint }}>
                            {done ? <Check size={13} strokeWidth={2.2} style={{ color: o.soft }} /> : <span className="size-[6px] rounded-full" style={{ background: now ? o.accent : "color-mix(in srgb, var(--theme-text) 18%, transparent)" }} />}
                            {step.label}
                        </li>
                    );
                })}
            </ol>
        </nav>
    );
}
