"use client";

// Variant 3, "Stage": the setup as a short show, in the words and type of the landing page, so the site and the
// app tell one story. From Arc: the first run is a show, and it is short. From the landing page: a headline in the
// theme's own face, the body in one plain paragraph, and the chapter rail at the foot. The real thing of each step
// stands on the right, lit from behind in the theme's color.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { AgentMark } from "../landing/parts";
import { useThemeLook } from "../variants/theme-explorer";
import { copy, repos, steps } from "./content";
import { everyToolReady, macName, stepOf, toolsReady, type Actions, type Flow } from "./flow";
import { AllowReplica, Button, ChosenProject, CodeEntry, Lights, MacChoice, NeverCopied, PairedCard, ProjectPicker, Spinner, ToolList, TourLine, ease, o } from "./parts";

const serif = new Set(["newsreader", "source-serif", "instrument-serif", "fraunces", "new-york"]);

export default function Stage({ flow, act }: { flow: Flow; act: Actions }) {
    const reduce = useReducedMotion();
    const { theme } = useThemeLook();
    const key = flow.screen + (flow.repo ? "-chosen" : "") + (flow.screen === "tools" && everyToolReady(flow) ? "-ready" : "");
    const words = wordsOf(flow);
    // A serif headline is set lighter and a touch looser than a grotesque, so both have the same color on the page.
    const face = serif.has(theme.display) ? { fontWeight: 450, letterSpacing: "-0.025em" } : { fontWeight: 650, letterSpacing: "-0.032em" };
    return (
        <div className="relative flex h-full flex-col overflow-hidden">
            <div aria-hidden className="pointer-events-none absolute inset-0" style={{ background: "radial-gradient(900px 640px at 76% 48%, color-mix(in srgb, var(--theme-accent) 11%, transparent), transparent 70%)" }} />
            <header className="relative flex h-11 shrink-0 items-center pl-5 pr-4">
                <Lights />
                <Button kind="quiet" size="sm" className="ml-auto">
                    Skip setup
                </Button>
            </header>
            <AnimatePresence mode="wait" initial={false}>
                <motion.main
                    key={key}
                    initial={{ opacity: 0 }}
                    animate={{ opacity: 1 }}
                    exit={{ opacity: 0 }}
                    transition={{ duration: reduce ? 0 : 0.2, ease }}
                    className="relative grid min-h-0 flex-1 grid-cols-[minmax(0,1fr)_minmax(520px,580px)] items-center gap-[clamp(48px,6vw,104px)] pb-[84px] pl-[clamp(64px,7vw,120px)] pr-[clamp(48px,6vw,104px)]"
                >
                    <section>
                        <h1 className="whitespace-pre-line text-[clamp(52px,4.9vw,76px)] leading-[0.98]" style={{ fontFamily: o.display, color: o.text, ...face }}>
                            {words.display}
                        </h1>
                        <p className="mt-7 max-w-[470px] text-pretty text-[16.5px] leading-[1.6]" style={{ color: o.soft }}>
                            {words.body}
                        </p>
                        <div className="mt-9 flex items-center gap-2.5">
                            <Actions flow={flow} act={act} />
                        </div>
                    </section>
                    <motion.section initial={{ y: reduce ? 0 : 10 }} animate={{ y: 0 }} transition={{ duration: reduce ? 0 : 0.28, ease }}>
                        <Thing flow={flow} act={act} />
                    </motion.section>
                </motion.main>
            </AnimatePresence>
            <Rail flow={flow} />
        </div>
    );
}

function wordsOf(flow: Flow): { display: string; body: string } {
    switch (flow.screen) {
        case "welcome":
            return { display: copy.welcome.display, body: copy.welcome.body };
        case "where":
            return { display: copy.where.display, body: copy.where.body };
        case "code":
            return { display: copy.code.display, body: copy.code.body };
        case "waiting":
            return { display: copy.waiting.display, body: copy.waiting.body };
        case "paired":
            return { display: copy.paired.display, body: copy.paired.body };
        case "tools":
            return everyToolReady(flow) ? { display: copy.tools.readyDisplay, body: copy.tools.body } : { display: copy.tools.display, body: copy.tools.body };
        case "project":
            return flow.repo ? { display: copy.project.chosenDisplay, body: copy.project.chosenBody(repos.find((repo) => repo.id === flow.repo)?.name ?? repos[0].name, macName(flow)) } : { display: copy.project.display, body: copy.project.body };
    }
}

function Actions({ flow, act }: { flow: Flow; act: Actions }) {
    const back = (
        <Button kind="quiet" size="lg" onClick={act.back}>
            {copy.nav.back}
        </Button>
    );
    switch (flow.screen) {
        case "welcome":
            return (
                <>
                    <Button kind="primary" size="lg" onClick={act.start}>
                        {copy.welcome.start}
                    </Button>
                    <span className="ml-3 text-[13px]" style={{ color: o.mute }}>
                        {copy.welcome.length}
                    </span>
                </>
            );
        case "where":
            return (
                <>
                    <Button kind="primary" size="lg" onClick={act.fromWhere}>
                        {copy.nav.next}
                    </Button>
                    {back}
                </>
            );
        case "code":
            return (
                <>
                    <Button kind="primary" size="lg" onClick={act.connect} disabled={flow.code.length < 12}>
                        {copy.code.connect}
                    </Button>
                    {back}
                </>
            );
        case "waiting":
            return (
                <>
                    <Button size="lg" onClick={act.cancelPairing}>
                        {copy.waiting.cancel}
                    </Button>
                    <span className="ml-3 flex items-center gap-2.5 text-[13px] tabular-nums" style={{ color: o.mute }}>
                        <Spinner size={13} />
                        {copy.waiting.left}
                    </span>
                </>
            );
        case "paired":
            return (
                <>
                    <Button kind="primary" size="lg" onClick={() => act.go("tools")}>
                        {copy.nav.next}
                    </Button>
                    {back}
                </>
            );
        case "tools":
            return (
                <>
                    <Button kind="primary" size="lg" onClick={() => act.go("project")} disabled={!toolsReady(flow)}>
                        {copy.nav.next}
                    </Button>
                    {toolsReady(flow) ? (
                        back
                    ) : (
                        <Button kind="quiet" size="lg" onClick={() => act.go("project")}>
                            {copy.nav.skip}
                        </Button>
                    )}
                </>
            );
        case "project":
            return flow.repo ? (
                <>
                    <Button kind="primary" size="lg">
                        {copy.tour.start}
                    </Button>
                    <Button kind="quiet" size="lg">
                        {copy.tour.skip}
                    </Button>
                </>
            ) : (
                <>
                    <Button kind="quiet" size="lg" onClick={act.back} className="-ml-5">
                        {copy.nav.back}
                    </Button>
                    <Button kind="quiet" size="lg">
                        {copy.nav.skip}
                    </Button>
                </>
            );
    }
}

function Thing({ flow, act }: { flow: Flow; act: Actions }) {
    switch (flow.screen) {
        case "welcome":
            return (
                <div className="flex justify-center">
                    <AgentMark seed="pitwall" size={232} style={{ boxShadow: "inset 0 0 0 1px var(--theme-line), 0 40px 80px -40px rgba(0,0,0,0.8)" }} />
                </div>
            );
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
            return flow.repo ? (
                <div className="flex flex-col gap-3">
                    <ChosenProject flow={flow} act={act} />
                    <TourLine />
                </div>
            ) : (
                <ProjectPicker flow={flow} act={act} />
            );
    }
}

/** The chapter rail of the landing page: a tick for each step, the one in front lit, and its name. */
function Rail({ flow }: { flow: Flow }) {
    const at = steps.findIndex((step) => step.id === stepOf(flow.screen));
    return (
        <nav aria-label="Setup steps" className="absolute bottom-8 left-[clamp(64px,7vw,120px)] flex items-center gap-4">
            <span className="flex items-end gap-[5px]" aria-hidden>
                {steps.map((step, index) => (
                    <span key={step.id} className="w-[3px] rounded-full transition-[height,background-color] duration-200" style={{ height: index === at ? 16 : 10, background: index === at ? o.accent : index < at ? o.soft : "color-mix(in srgb, var(--theme-text) 20%, transparent)" }} />
                ))}
            </span>
            <span className="flex items-baseline gap-2.5 text-[13px]">
                <span className="tabular-nums" style={{ color: o.mute }}>
                    {String(at + 1).padStart(2, "0")}
                </span>
                <span style={{ color: o.text }}>{steps[at].label}</span>
            </span>
        </nav>
    );
}
