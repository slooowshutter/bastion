"use client";

// Habits: agents that run every week by themselves (TODO.md, section 15).
// The page is affectUI's screen "Agent / Schedules", in the Dashboard's tab instead of its own app: the hours around now
// on one line with a mark for each run, every habit with its clock, its next run and how the last one ended, a switch
// to pause it, and on the right the habit in front: Run now, its task, its next runs to skip and what each last run made.
// "New habit" opens affectUI's Stepper Form in a Dialog: a ready task or your own, what it may produce, its clock.
// A run started by hand ends after a few seconds here, with what it made in the history and in a toast.

import { Add01Icon } from "@hugeicons/core-free-icons";
import { HugeiconsIcon } from "@hugeicons/react";
import { useEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { AgentSchedulesScreen, type ScheduleLabels } from "@/components/ui/agent-schedules";
import { Button } from "@/components/ui/button-clean";
import { Dialog } from "@/components/ui/dialog-clean";
import { Select } from "@/components/ui/select-clean";
import { StepperChoices, StepperField, StepperForm, StepperInput, StepperReview, type Step } from "@/components/ui/stepper-form-clean";
import { TextArea } from "@/components/ui/text-area-clean";
import { say } from "../../data-area/kit";
import { hosts } from "../data";
import { column } from "../kit";
import { SHORT_RUN, blank, clockWords, habitOf, makesWords, projects, starters, startHabits, type Habit, type NewHabit } from "./habits.data";
import "./habits.css";
import "./flat-shell.css";

/** The screen's words, in the owner's: a schedule is a habit. */
const labels: ScheduleLabels = {
    schedules: "Habits",
    schedule: "Habit",
    agentActivity: "What the agents do",
    noRunsYet: "It has not run yet",
    emptyTitle: "No habit yet",
    emptyText: "A habit is a task with a clock. Make one, or tell Chief what to do every week.",
    askInThread: "Ask Chief",
    nothingOpenText: "Pick a habit to see its next runs and what the last ones made.",
    loading: "Loading the habits",
};

/** The screen sits in affectUI's app shell, whose own search opens on Cmd-K. The Dashboard has no such search: the key stays quiet. */
function useQuietShellSearch() {
    useEffect(() => {
        const quiet = (event: KeyboardEvent) => {
            if ((event.metaKey || event.ctrlKey) && event.key.toLowerCase() === "k") event.stopImmediatePropagation();
        };
        document.addEventListener("keydown", quiet, true);
        return () => document.removeEventListener("keydown", quiet, true);
    }, []);
}

const steps: Step<NewHabit>[] = [
    {
        id: "task",
        title: "Task",
        heading: "What should it do every week?",
        description: "Start from a ready habit, or write your own.",
        render: ({ values, setValues }) => (
            <StepperChoices
                label="The task"
                value={values.starter}
                options={starters.map((starter) => ({ value: starter.id, title: starter.title, description: starter.does }))}
                onChange={(id) => {
                    const starter = starters.find((item) => item.id === id) ?? starters[0];
                    setValues({ starter: id, name: starter.name, prompt: starter.prompt });
                }}
            />
        ),
    },
    {
        id: "words",
        title: "Words",
        heading: "Its name and its words",
        description: "The words are the habit. Say what it looks at, what it does, and when it stops.",
        render: ({ values, setValues }) => (
            <>
                <StepperField name="name" label="Name">
                    <StepperInput value={values.name} placeholder="Flaky tests" onChange={(event) => setValues({ name: event.target.value })} />
                </StepperField>
                <StepperField name="project" label="Project">
                    <Select aria-label="Project" value={values.project} options={projects.map((project) => ({ value: project, label: project }))} onChange={(project) => setValues({ project })} />
                </StepperField>
                <StepperField name="prompt" label="What it does">
                    <TextArea aria-label="What it does" minRows={4} maxRows={8} value={values.prompt} placeholder="Every week, look at…" onChange={(event) => setValues({ prompt: event.target.value })} />
                </StepperField>
            </>
        ),
        validate: (values) => ({
            name: values.name.trim() ? undefined : "Give the habit a name",
            prompt: values.prompt.trim().length >= 20 ? undefined : "Say what it looks at and what it does, in a sentence or two",
        }),
    },
    {
        id: "rules",
        title: "Rules",
        heading: "What it may produce, and when",
        description: "The engine holds a habit to this, not the words above. It never merges and never pushes to main.",
        render: ({ values, setValues }) => (
            <>
                <StepperField name="makes" label="It may produce">
                    <StepperChoices
                        label="It may produce"
                        value={values.makes}
                        onChange={(makes) => setValues({ makes: makes === "report" ? "report" : "prs" })}
                        options={[
                            { value: "prs", title: makesWords.prs, description: "3 PRs at most. Always a draft, always your review, on its own branch." },
                            { value: "report", title: makesWords.report, description: "It only reads, and tells you what it found in Needs you." },
                        ]}
                    />
                </StepperField>
                <StepperField name="clock" label="Its clock">
                    <StepperChoices
                        label="Its clock"
                        value={values.clock}
                        onChange={(clock) => setValues({ clock: clock === "monday" ? "monday" : "reset" })}
                        options={[
                            { value: "reset", title: clockWords.reset, description: "In the last 12 hours before its account resets, when 20% is left: usage that would be lost." },
                            { value: "monday", title: clockWords.monday, description: "A day and an hour, for an agent with no weekly window." },
                        ]}
                    />
                </StepperField>
            </>
        ),
    },
    {
        id: "review",
        title: "Review",
        heading: "Ready to start",
        description: `It runs on ${hosts.home.name}, in a new workspace each time, for one hour at most.`,
        render: ({ values, goTo }) => (
            <StepperReview
                onEdit={goTo}
                rows={[
                    { label: "Habit", value: values.name.trim(), aside: values.project, detail: values.prompt.trim(), step: "words" },
                    { label: "Produces", value: makesWords[values.makes], step: "rules" },
                    { label: "Clock", value: clockWords[values.clock], step: "rules" },
                ]}
            />
        ),
    },
];

export function Page() {
    const [habits, setHabits] = useState<Habit[]>(() => startHabits(Date.now()));
    const [making, setMaking] = useState(false);
    const frame = useRef<HTMLDivElement>(null);
    /** Two places of the screen that the page adds to: its header (the button "New habit") and the end of its list (the rule every habit keeps). */
    const [head, setHead] = useState<Element | null>(null);
    const [foot, setFoot] = useState<Element | null>(null);
    const made = useRef(0);
    const timers = useRef<ReturnType<typeof setTimeout>[]>([]);
    useQuietShellSearch();

    /** A run ended: what it made goes on top of the habit's last runs, and a toast says it. */
    const latest = useRef(habits);
    latest.current = habits;
    const finish = (id: string, started: number) => {
        const habit = latest.current.find((item) => item.id === id);
        if (!habit) return;
        const [ending, ...rest] = habit.endings;
        setHabits((all) => all.map((item) => (item.id === id ? { ...item, history: [{ at: started, ...ending }, ...(item.history ?? [])], endings: [...rest, ending] } : item)));
        say(`${habit.name} ended. ${ending.summary}`);
    };

    useEffect(() => {
        // The screen's own header gets the button "New habit", and the run under way at the start ends when its time is over.
        setHead(frame.current?.querySelector(".ui-asch-head") ?? null);
        setFoot(frame.current?.querySelector(".ui-asch-col") ?? null);
        const now = Date.now();
        for (const habit of habits) {
            const started = habit.runs.findLast((run) => run <= now && now < run + (habit.duration ?? 0));
            if (started !== undefined) timers.current.push(setTimeout(() => finish(habit.id, started), started + (habit.duration ?? 0) - now));
        }
        const pending = timers.current;
        return () => pending.forEach(clearTimeout);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, []);

    const name = (id: string) => habits.find((habit) => habit.id === id)?.name ?? "The habit";
    const runNow = (id: string) => {
        const started = Date.now();
        // Started by hand, a run takes a few seconds here.
        setHabits((all) => all.map((habit) => (habit.id === id ? { ...habit, duration: SHORT_RUN } : habit)));
        say(`${name(id)} runs now on ${hosts.home.name}, in a new workspace`);
        timers.current.push(setTimeout(() => finish(id, started), SHORT_RUN));
    };
    const pause = (id: string, paused: boolean) => {
        setHabits((all) => all.map((habit) => (habit.id === id ? { ...habit, paused } : habit)));
        say(paused ? `Paused ${name(id)}. It runs again when you turn it on` : `${name(id)} is on again`);
    };
    const create = (form: NewHabit) => {
        const habit = habitOf(form, Date.now(), habits.length + made.current++);
        setHabits((all) => [...all, habit]);
        setMaking(false);
        say(`New habit: ${habit.name}. It first runs ${form.clock === "reset" ? "before the weekly reset" : "next Monday at 06:00"}`);
        // The new habit comes to the front: a click on its row, as the owner would.
        requestAnimationFrame(() => requestAnimationFrame(() => frame.current?.querySelector<HTMLElement>(`[data-asch-row="${habit.id}"]`)?.click()));
    };

    return (
        <div data-dashboard-page="habits" className="@container h-full overflow-hidden">
            <div className={`${column} h-full pb-1`}>
                <div ref={frame} data-demo="habits-list" className="h-full">
                    <AgentSchedulesScreen
                        schedules={habits}
                        defaultSelected="errors"
                        labels={labels}
                        onRunNow={runNow}
                        onPause={pause}
                        onSkip={(id, _at, skipped) => say(skipped ? `Skipped one run of ${name(id)}` : `The run of ${name(id)} is back`)}
                    />
                </div>
                {head
                    ? createPortal(
                          <span className="ml-auto flex">
                              <Button data-demo="habits-new" variant="secondary" size="sm" icon={<HugeiconsIcon icon={Add01Icon} size={14} strokeWidth={1.8} aria-hidden />} onClick={() => setMaking(true)}>
                                  New habit
                              </Button>
                          </span>,
                          head,
                      )
                    : null}
                {foot ? createPortal(<p className="px-2.5 text-[12.5px] leading-[1.5] text-[var(--at-soft)]">A habit runs on {hosts.home.name}, in a new workspace each time. It writes a report and draft PRs on its own branch, and nothing else: it never merges, and you review every one.</p>, foot) : null}
                <Dialog className="dash-habit-dialog" open={making} onOpenChange={setMaking} title="New habit" description="A saved task with a clock. Every run is a new workspace, like a chat you started yourself." width={560}>
                    {making ? <StepperForm<NewHabit> steps={steps} initialValues={blank} submitLabel="Create habit" onComplete={create} /> : null}
                </Dialog>
            </div>
        </div>
    );
}
