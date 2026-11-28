// The habits of the Dashboard's fake world (TODO.md, section 15): saved tasks with a clock, that the engine runs on
// Home Mac in a new workspace. The three the owner asked for (errors, database speed, security) run every week before
// the weekly reset, so they spend usage that would be lost. A run ends with draft PRs with proof, a report that needs
// the owner, a list of noise, or nothing.
// The block that shows them counts from the real clock and takes no "now": every time here is made from the real one.

import type { AgentSchedule, ScheduleOutcome } from "@/components/ui/agent-schedules";

const MINUTE = 60_000;
const HOUR = 60 * MINUTE;
const DAY = 24 * HOUR;
const WEEK = 7 * DAY;

/** How a run ends: the badge, and what it made in one line. */
export type Ending = { outcome: ScheduleOutcome; summary: string };
/** A habit, and how its next runs end (the page takes them in turn when a run finishes). */
export type Habit = AgentSchedule & { endings: Ending[] };

/** How long a run started by hand takes in this playground. A real one takes up to an hour. */
export const SHORT_RUN = 24_000;
export const beforeReset = "Weekly, before the reset";

/** One hue for every habit: the theme's accent, quieter for each next one. */
export const tones = ["var(--at-accent)", "color-mix(in srgb, var(--at-accent) 62%, var(--at-text))", "color-mix(in srgb, var(--at-accent) 58%, var(--at-soft))", "var(--at-soft)", "color-mix(in srgb, var(--at-soft) 70%, var(--at-raised))"];

/** A time every week: six weeks back, eight ahead. */
const weekly = (first: number) => Array.from({ length: 15 }, (_, index) => first + (index - 6) * WEEK);
const minute = (time: number) => Math.round(time / MINUTE) * MINUTE;
/** The next Monday at that hour, on the clock of this Mac. */
export function nextMonday(now: number, hour: number): number {
    const day = new Date(now);
    day.setHours(hour, 0, 0, 0);
    day.setDate(day.getDate() + ((8 - day.getDay()) % 7));
    return day.getTime() <= now ? day.getTime() + WEEK : day.getTime();
}

/** The habits as they stand at `now`: one runs, two start tonight, one waits for Monday, one is paused. */
export function startHabits(now: number): Habit[] {
    const errors = minute(now - 19 * MINUTE);
    const database = minute(now + 52 * MINUTE);
    const security = minute(now + 2 * HOUR + 40 * MINUTE);
    const flags = minute(now + 4 * HOUR + 10 * MINUTE);
    const monday = nextMonday(now, 7);
    return [
        {
            id: "errors",
            name: "Errors, from PostHog",
            project: "FitFight",
            tone: tones[0],
            cadence: beforeReset,
            prompt: "Read FitFight's errors of the last 7 days in PostHog: the new ones and the ones that rise, sorted by people affected. Take only an error with at least 10 events or 3 people, and never the known noise. Find the code from the stack trace, write a test that fails, fix it and run the tests. One draft PR for each error, 3 at most, with the PostHog link, the cause in 3 lines and the proof. With no clear fix, write what you found and what you tried.",
            runs: weekly(errors),
            duration: 46 * MINUTE,
            history: [
                { at: errors - WEEK, outcome: "done", summary: "2 draft PRs with proof: a crash on the fight page, an upload that failed" },
                { at: errors - 2 * WEEK, outcome: "needs", summary: "No clear fix for the timeout of the Strava sync: what it found and what it tried" },
                { at: errors - 3 * WEEK, outcome: "done", summary: "1 draft PR, and a list of noise: 3 sources to silence in PostHog" },
            ],
            endings: [
                { outcome: "done", summary: "1 draft PR with proof: the standings page broke on a tie" },
                { outcome: "done", summary: "Nothing found: no error reached 10 events" },
            ],
        },
        {
            id: "database",
            name: "Database speed, on Postgres",
            project: "FitFight",
            tone: tones[1],
            cadence: beforeReset,
            prompt: "With the read-only role, read FitFight's slowest queries by total time, the tables with many full scans, and the unused and duplicate indexes. For each index you want, make a hypothetical one with hypopg and compare the cost before and after. Propose an index only if the cost of a query in the top 20 falls by at least half. Write the migration with CREATE INDEX CONCURRENTLY, as a draft PR with the query, how often it runs and both costs. Never write on the database.",
            runs: weekly(database),
            duration: SHORT_RUN,
            history: [
                { at: database - WEEK, outcome: "done", summary: "1 draft PR: an index for the fights of a group. The cost falls from 1,840 to 96" },
                { at: database - 2 * WEEK, outcome: "done", summary: "Nothing found" },
                { at: database - 3 * WEEK, outcome: "needs", summary: "2 indexes are never used: in the report only, for you to judge" },
            ],
            endings: [
                { outcome: "done", summary: "1 draft PR: an index for the members of a group. The cost falls from 912 to 38" },
                { outcome: "done", summary: "Nothing found: no query of the top 20 gets twice as fast" },
            ],
        },
        {
            id: "security",
            name: "Security check",
            project: "FitFight",
            tone: tones[2],
            cadence: beforeReset,
            prompt: "Read the code, the config and the dependencies of FitFight: only what changed since the last run, and the whole repository every fourth run. Look for routes and actions with no auth check, user input that reaches SQL, the shell, HTML or a file path, secrets in the code or in the git history, server keys in the client bundle, tables with no row level security, risky CI and known holes in dependencies. Try to disprove each finding before you report it. Small clear fixes as draft PRs, 3 at most. Findings stay in Bastion: never an issue, and no PR title that describes the hole. Nothing against the live app.",
            runs: weekly(security),
            duration: SHORT_RUN,
            history: [
                { at: security - WEEK, outcome: "needs", summary: "1 route with no auth check, fixed in a draft PR. 2 findings wait in the report" },
                { at: security - 2 * WEEK, outcome: "done", summary: "Nothing found in what changed since the last run" },
                { at: security - 3 * WEEK, outcome: "done", summary: "The whole repository, as every fourth run: 1 dependency update as a draft PR" },
            ],
            endings: [
                { outcome: "needs", summary: "1 finding needs you: a server key reaches the client bundle" },
                { outcome: "done", summary: "Nothing found in what changed since the last run" },
            ],
        },
        {
            id: "summary",
            name: "Weekly summary",
            tone: tones[3],
            cadence: "Every Monday at 07:00",
            prompt: "Write one page for Monday morning: what shipped last week in every project, what the habits found, and the usage of the week on each Claude account. Plain words, short sentences. Chief reads it out when you ask what happened.",
            runs: weekly(monday),
            duration: SHORT_RUN,
            history: [
                { at: monday - WEEK, outcome: "done", summary: "One page: 9 pull requests merged, 3 found by habits, 38% of the week used" },
                { at: monday - 2 * WEEK, outcome: "done", summary: "One page: 6 pull requests merged, 1 found by a habit, 44% of the week used" },
            ],
            endings: [{ outcome: "done", summary: "One page: 7 pull requests merged so far, 2 found by habits" }],
        },
        {
            id: "flags",
            name: "Old flags",
            project: "FitFight",
            tone: tones[4],
            cadence: beforeReset,
            prompt: "Find the PostHog flags of FitFight that stayed at 100% or at 0% for 30 days. For each one, a draft PR that removes the flag and the dead branch of code, 3 at most.",
            runs: weekly(flags),
            duration: SHORT_RUN,
            paused: true,
            history: [{ at: flags - 4 * WEEK, outcome: "done", summary: "1 draft PR: the flag new-standings and its dead branch are gone" }],
            endings: [{ outcome: "done", summary: "Nothing found: no flag stayed at 100% or 0% for 30 days" }],
        },
    ];
}

// A new habit ---------------------------------------------------------------------------------------------------------

/** The habits ready to start from: the suggestions of section 15.3, and a blank one. */
export const starters: { id: string; title: string; does: string; name: string; prompt: string }[] = [
    { id: "flaky", title: "Flaky tests", does: "Tests that failed, then passed on a rerun this week: a fix or a report. Never a skip.", name: "Flaky tests", prompt: "Find the tests that failed and then passed on a rerun in CI this week. For each one, find why it is not steady and fix it, or report what you found. Never skip a test." },
    { id: "pages", title: "Slow pages", does: "The slowest page of the week, and a PR with the numbers before and after.", name: "Slow pages", prompt: "Read the web vitals of the week in PostHog and take the slowest page. Find what makes it slow, fix it, and open a draft PR with the numbers before and after." },
    { id: "updates", title: "Dependencies", does: "Patch and minor updates in one PR, with the tests run.", name: "Dependencies", prompt: "Update the dependencies that have a patch or a minor version, in one draft PR, and run the tests. Leave the major versions for a report." },
    { id: "own", title: "Your own", does: "You write what it looks at and what it does.", name: "", prompt: "" },
];
export const projects = ["FitFight", "Bastion", "Voice agent", "Pitlane"];

export type NewHabit = { starter: string; name: string; project: string; prompt: string; makes: "prs" | "report"; clock: "reset" | "monday" };
export const blank: NewHabit = { starter: "flaky", name: starters[0].name, project: projects[0], prompt: starters[0].prompt, makes: "prs", clock: "reset" };
export const makesWords: Record<NewHabit["makes"], string> = { prs: "Draft PRs and a report", report: "A report only" };
export const clockWords: Record<NewHabit["clock"], string> = { reset: "Before the weekly reset", monday: "Monday at 06:00" };

/** The habit a finished form makes. Its first run: tonight before the reset, or next Monday at 6:00. */
export function habitOf(form: NewHabit, now: number, index: number): Habit {
    const first = form.clock === "reset" ? minute(now + 3 * HOUR + 30 * MINUTE) : nextMonday(now, 6);
    const rule = form.makes === "prs" ? " Open draft PRs, 3 at most, and write a report." : " Write a report only: change nothing.";
    return {
        id: `new-${index}`,
        name: form.name.trim(),
        project: form.project,
        tone: tones[index % tones.length],
        cadence: form.clock === "reset" ? beforeReset : "Every Monday at 06:00",
        prompt: form.prompt.trim() + rule,
        runs: Array.from({ length: 9 }, (_, week) => first + week * WEEK),
        duration: SHORT_RUN,
        history: [],
        endings: [form.makes === "prs" ? { outcome: "done", summary: "1 draft PR with proof, and a short report" } : { outcome: "needs", summary: "A report waits for you in Needs you" }, { outcome: "done", summary: "Nothing found" }],
    };
}
