// Every word of the tour, and the order of its steps. The voice and the chapter names are the landing page's
// (app/landing/content.ts), so the site and the app tell one story: each step names its landing chapter by id,
// and shows that chapter's own name. The sample workspace is the landing's too: "Standings tie-break" in fitfight.

import { chapters } from "../../landing/content";
import { homeMac, repos } from "../content";

export type StepId = "chat" | "changes" | "terminal" | "editor" | "palette" | "layout";

export type Step = {
    id: StepId;
    /** The landing chapter this step tells, by id. */
    chapter: string;
    title: string;
    body: string;
    /** What the card says while the step's own thing runs, in place of Next. */
    wait?: string;
};

export const steps: Step[] = [
    {
        id: "chat",
        chapter: "approve",
        title: "Nothing runs until you say Allow.",
        body: "When an agent wants to run a command, it asks first. One click, and it runs on Home Mac.",
        wait: "Starting it on Home Mac",
    },
    {
        id: "changes",
        chapter: "review",
        title: "Read all Changes before you merge.",
        body: "The diff of the branch sits beside the chat: every file the agent touched, with its lines added and removed.",
    },
    {
        id: "terminal",
        chapter: "machines",
        title: "Your Macs are the cloud.",
        body: "The tests run on Home Mac, the Mac that stays awake. Every terminal says which Mac it is on.",
        wait: "Running on Home Mac",
    },
    {
        id: "editor",
        chapter: "editor",
        title: "A real editor, one click from the chat.",
        body: "Click a line of the diff and the file opens there, as a tab beside the chat.",
    },
    {
        id: "palette",
        chapter: "palette",
        title: "Everything is one ⌘P away.",
        body: "A few letters find a file. Type > to run a command or change any setting.",
    },
    {
        id: "layout",
        chapter: "dock",
        title: "This window is yours now.",
        body: "Every panel is a tab: drag it anywhere, or double-click it to give it the whole window. “Reset the layout” brings this one back.",
    },
];

/** The landing's own name for a step's chapter ("Approvals", "Review", "Layout"). */
export const chapterName = (step: Step) => chapters.find((chapter) => chapter.id === step.chapter)?.nav ?? "";

const project = repos[0];

export const copy = {
    skip: "Skip the tour",
    next: "Next",
    start: "Start your first agent",
    again: "Play the tour again",
    /** Under the end's buttons: the project the setup picked, where the first agent starts. */
    where: `It starts in ${project.name}, on ${homeMac.name}.`,
    of: (at: number, count: number) => `${at} of ${count}`,
    /** The tab the setup closes into the chat (onboarding/v2-checklist.tsx). */
    getStarted: "Get started",
    setUp: "Set up Pitwall",
    /** The palette's word: the standings route the agent changed. */
    search: "standings",
    /** The command typed in the terminal: the one the agent ran, as the landing's tests terminal shows it. */
    command: "npm test -- lib/scoring",
};
