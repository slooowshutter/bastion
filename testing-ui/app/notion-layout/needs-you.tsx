"use client";

// Home's page Needs you, in the Notion layout: every decision, test and task that waits on the owner, from every
// workspace (TODO.md, section 30). On the left, the list in the owner's order, as clean rows in groups: what stops an
// agent, what to test, what to do, the decisions whose default stands (folded), and what was done today. On the right,
// set apart by one line, the item in front: its ask as a callout with every answer as a button, then what it takes to
// act on it. The state and every answer are the Classic page's own (dashboard/pages/needs-you.tsx, dashboard/state.ts).

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUpRight, CircleAlert, CircleCheck, Copy, FlaskConical, Hand, KeyRound, ListTodo, Play, SendHorizontal, type LucideIcon } from "lucide-react";
import { useEffect, useRef, useState, type KeyboardEvent, type ReactNode } from "react";
import { say } from "../data-area/kit";
import { setDashboardPage } from "../dashboard";
import { ago, fmt, hosts, workspaceById, type DashAgent } from "../dashboard/data";
import { AgentMark, ToolMark } from "../dashboard/kit";
import { clearedToday, defaults, failureOf, happens, projectOf, riviera, tasks, tests, tiedFight, type Cleared, type Decide, type Do, type Item, type Kind, type Link, type Option, type Picture, type Test } from "../dashboard/pages/needs-you.data";
import { clockNow, selectAgent, useClock, useDashboard, type Dashboard } from "../dashboard/state";
import { ProjectMark, ProjectPicker, projectOfWorkspace, useProjects, useScope } from "../shared/project-tools";
import { setHomeMode } from "../variants/v11-home-mode";
import { Button, Callout, Caret, Facts, Fold, Heading, Segmented, Spinner, Status, Tag, ease, mono, n, stroke, tones, type Tone } from "./notion";

type Group = "stops" | "test" | "do" | "defaults";
const groups: { id: Group; name: string; tone: Tone }[] = [
    { id: "stops", name: "Stops an agent", tone: "orange" },
    { id: "test", name: "To test", tone: "blue" },
    { id: "do", name: "To do", tone: "purple" },
    { id: "defaults", name: "Defaults that stand", tone: "default" },
];

/** One line of the list: an agent that asks or failed (`live`), or an item of needs-you.data.ts. */
type Entry = { id: string; group: Group; kind: Kind; title: string; workspace: string | null; project: string; /** When it started to wait, on the world's clock. */ since: number; cost: string; live?: DashAgent; item?: Item };
/** Cleared today, with the time on the world's clock. */
type Done = Omit<Cleared, "at"> & { at: number };
type Answer = { option: string } | { text: string };
type Clear = (how: string, by?: Done["by"]) => void;
/** The keys of the item in front. It answers true when it used the key. */
type Keys = (event: KeyboardEvent<HTMLElement>) => boolean;
type KeysRef = { current: Keys | null };

const numbers = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"];
const word = (count: number) => numbers[count] ?? String(count);
/** Every item of the data file. The tied fight shows once its dev server may run, Riviera was cleared this afternoon. */
const everything: Item[] = [...tests, tiedFight, riviera, ...tasks, ...defaults];
const groupOf = (item: Item): Group => (item.kind === "test" ? "test" : item.kind === "do" ? "do" : "defaults");
const firstSentence = (text: string) => text.match(/^[^?.]*[?.]/)?.[0] ?? text;
const sentence = (text: string) => (/[?.!]$/.test(text) ? text : `${text}.`);
const proposalOf = (item: Item | undefined): Option | undefined => (item?.kind === "decide" ? item.options.find((option) => option.proposed) : undefined);
const doneWords = (item: Done) => (item.by === "you" ? `${item.how}, by you at ${fmt.clock(item.at)}` : item.by === "engine" ? `Closed by the engine at ${fmt.clock(item.at)}: ${item.how.toLowerCase()}` : `Merged by Chief at ${fmt.clock(item.at)}: ${item.how.toLowerCase()}`);

const focusRing = "outline-none focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--theme-accent)]";
const codeWash = "rgba(0,0,0,0.22)";
const typing = (event: KeyboardEvent<HTMLElement>) => event.target instanceof HTMLElement && event.target.closest("input, textarea, select, [contenteditable='true']") !== null;
const onControl = (event: KeyboardEvent<HTMLElement>) => event.target instanceof HTMLElement && event.target.closest("button, a") !== null;
const plain = (event: KeyboardEvent<HTMLElement>) => !event.metaKey && !event.ctrlKey && !event.altKey && !event.shiftKey;

/** The item in front hands the page its keys, so they work as soon as the column has the focus. */
function useKeys(keys: KeysRef, handle: Keys) {
    useEffect(() => {
        keys.current = handle;
        return () => {
            if (keys.current === handle) keys.current = null;
        };
    });
}

const kindLook: Record<Kind, { label: string; tone: Tone; icon: LucideIcon }> = {
    decide: { label: "Decide", tone: "orange", icon: Hand },
    test: { label: "Test", tone: "blue", icon: FlaskConical },
    do: { label: "Do", tone: "purple", icon: ListTodo },
};
const lookOf = (entry: Entry) => (entry.live?.status === "failed" ? { label: "Failed", tone: "red" as Tone, icon: CircleAlert } : kindLook[entry.kind]);

function KindIcon({ entry }: { entry: Entry }) {
    const look = lookOf(entry);
    return (
        <span className="flex size-7 shrink-0 items-center justify-center rounded-[7px]" style={{ background: tones[look.tone].wash, color: tones[look.tone].dot }}>
            <look.icon size={15} strokeWidth={stroke} aria-hidden />
        </span>
    );
}

/** A ticked Notion to-do. */
function Ticked() {
    return (
        <span role="img" aria-label="Done" className="flex size-4 shrink-0 items-center justify-center rounded-[3px]" style={{ background: n.accent }}>
            <svg viewBox="0 0 12 12" width="10" height="10" aria-hidden>
                <path d="M2.5 6.2 5 8.5 9.5 3.5" fill="none" stroke="var(--theme-window)" strokeWidth="1.9" strokeLinecap="round" strokeLinejoin="round" />
            </svg>
        </span>
    );
}

/** The quiet choices of `Segmented`, each with its count beside its name. */
function KindFilter({ value, onChange, count }: { value: "all" | Kind; onChange: (kind: "all" | Kind) => void; count: (kind: Kind) => number }) {
    const options: { id: "all" | Kind; label: string }[] = [
        { id: "all", label: "All" },
        { id: "decide", label: "Decide" },
        { id: "test", label: "Test" },
        { id: "do", label: "Do" },
    ];
    return (
        <div role="radiogroup" aria-label="Kind of item" className="flex h-7 shrink-0 items-center rounded-[7px] p-0.5" style={{ background: n.tint }}>
            {options.map((option) => {
                const active = option.id === value;
                return (
                    <button
                        key={option.id}
                        type="button"
                        role="radio"
                        aria-checked={active}
                        onClick={() => onChange(option.id)}
                        className={`flex h-6 items-center gap-1.5 rounded-[5px] px-2.5 text-[13px] transition-colors duration-100 ${focusRing} ${active ? "" : "hover:text-[var(--theme-text)]"}`}
                        style={{ background: active ? n.press : undefined, color: active ? n.text : n.soft }}
                    >
                        {option.label}
                        {option.id === "all" ? null : (
                            <span className="tabular-nums" style={{ color: n.faint }}>
                                {count(option.id)}
                            </span>
                        )}
                    </button>
                );
            })}
        </div>
    );
}

// The page ------------------------------------------------------------------------------------------------------------

export function NotionNeedsYou({ fallback }: { fallback: ReactNode }) {
    // Built: the Classic page it was given to show meanwhile is not needed any more.
    void fallback;
    const dash = useDashboard();
    const now = useClock(15_000);
    const reduced = useReducedMotion();
    const [kind, setKind] = useState<"all" | Kind>("all");
    // The project in front (the Sidebar's switcher): only its workspaces' items. An item about the owner's Macs belongs to no project.
    const projects = useProjects();
    const scope = useScope();
    const inScope = (entry: Entry) => !scope || projectOfWorkspace(projects, entry.workspace)?.id === scope.id;
    const [picked, setPicked] = useState<string | null>(null);
    /** Items of the data file that are cleared. */
    const [gone, setGone] = useState<string[]>([riviera.id]);
    /** Set aside until tomorrow, the last one last. */
    const [later, setLater] = useState<string[]>([]);
    const [cleared, setCleared] = useState<Done[]>(() => clearedToday.map((item) => ({ ...item, at: ago(item.at) })));
    const [unfolded, setUnfolded] = useState(false);
    const pane = useRef<HTMLElement>(null);
    const list = useRef<HTMLElement>(null);
    const keys = useRef<Keys | null>(null);

    // Standings tie-break asked for its dev server to show a page. Once it may run, that page is there to test.
    const tie = dash.byId.get(tiedFight.workspace ?? "");
    const tieRuns = tie?.status === "running" || tie?.status === "paused";
    const tieSince = useRef<number | null>(null);
    if (tieRuns && tieSince.current === null) tieSince.current = clockNow();

    // The list, in the owner's order: an agent that asks, then the ones that failed (the longest wait first), the
    // tests (the oldest first), the tasks, the defaults. What was set aside for later goes to the end of its group.
    const stops: Entry[] = dash.needsYou
        .map((agent): Entry => {
            const asks = agent.status === "waiting";
            return {
                id: agent.id,
                group: "stops",
                kind: "decide",
                title: asks ? firstSentence(agent.ask?.question ?? agent.task) : failureOf(agent).title,
                workspace: agent.workspace,
                project: projectOf[workspaceById.get(agent.id)?.repo ?? ""] ?? "",
                since: asks ? (agent.steps.at(-1)?.at ?? now) : (agent.ended ?? now),
                cost: "The agent is stopped on this",
                live: agent,
            };
        })
        .sort((a, b) => Number(b.live?.status === "waiting") - Number(a.live?.status === "waiting") || a.since - b.since)
        .filter(inScope);
    const own: Entry[] = everything
        .filter((item) => !gone.includes(item.id) && (item.id !== tiedFight.id || tieRuns))
        .map((item): Entry => ({ id: item.id, group: groupOf(item), kind: item.kind, title: item.title, workspace: item.workspace, project: item.project, since: item.id === tiedFight.id ? (tieSince.current ?? now) : ago(item.waited), cost: item.cost, item }))
        .sort((a, b) => (a.group === "test" && b.group === "test" ? a.since - b.since : 0))
        .filter(inScope);
    const after = (id: string) => later.indexOf(id);
    const all = [...stops, ...own].sort((a, b) => groups.findIndex((group) => group.id === a.group) - groups.findIndex((group) => group.id === b.group) || after(a.id) - after(b.id));
    const shown = all.filter((entry) => kind === "all" || entry.kind === kind);
    /** What the arrows of the list and "the next one" walk through: the folded group is out of the way. */
    const reachable = shown.filter((entry) => entry.group !== "defaults" || unfolded);
    const current = shown.find((entry) => entry.id === picked) ?? reachable[0] ?? shown[0] ?? null;
    const count = (which: Kind) => all.filter((entry) => entry.kind === which).length;

    const next = (id: string) => {
        const at = reachable.findIndex((entry) => entry.id === id);
        return (at < 0 ? reachable[0] : (reachable[at + 1] ?? reachable[at - 1]))?.id ?? null;
    };
    const pick = (id: string) => {
        setPicked(id);
        // Stacked (a narrow tab): the item is below the list, so it comes into view.
        const stacked = pane.current && list.current && pane.current.getBoundingClientRect().top >= list.current.getBoundingClientRect().bottom;
        if (stacked) pane.current?.scrollIntoView({ behavior: reduced ? "auto" : "smooth", block: "start" });
    };
    /** An item is answered: it goes to "Done today", and the next one comes in front. */
    const clear = (entry: Entry, how: string, by: Done["by"] = "you") => {
        setCleared((before) => [{ id: entry.id, title: entry.title, by, how, at: clockNow(), item: entry.item }, ...before.filter((item) => item.id !== entry.id)]);
        if (entry.item) setGone((before) => [...before, entry.id]);
        setLater((before) => before.filter((id) => id !== entry.id));
        // The next one comes in front, unless the owner already went to another item (a check can take a moment).
        const then = next(entry.id);
        setPicked((front) => (front === entry.id || (front === null && current?.id === entry.id) ? then : front));
    };
    const setAside = (entry: Entry) => {
        setLater((before) => [...before.filter((id) => id !== entry.id), entry.id]);
        setPicked(next(entry.id));
        say(`Later: ${sentence(entry.title)} It comes back tomorrow at 9:00`);
    };
    const reopen = (item: Done) => {
        setGone((before) => before.filter((id) => id !== item.id));
        setCleared((before) => before.filter((other) => other.id !== item.id));
        setPicked(item.id);
        say(`Reopened: ${item.title}`);
    };
    const takeDefaults = () => {
        const open = all.filter((entry) => entry.group === "defaults");
        const at = clockNow();
        setCleared((before) => [...open.map((entry): Done => ({ id: entry.id, title: entry.title, by: "you", how: proposalOf(entry.item)?.title ?? "The default", at, item: entry.item })), ...before]);
        setGone((before) => [...before, ...open.map((entry) => entry.id)]);
        if (current && open.some((entry) => entry.id === current.id)) setPicked(reachable.find((entry) => entry.group !== "defaults")?.id ?? null);
        say(`Took ${open.length === 1 ? "the default" : `the ${open.length} defaults`}. Each answer went back to where it was asked`);
    };

    // Another item in front: the column starts at its top, and keeps the keyboard when the item it held was answered.
    const shownId = current?.id ?? null;
    const lastId = useRef(shownId);
    useEffect(() => {
        if (lastId.current === shownId) return;
        lastId.current = shownId;
        pane.current?.scrollTo({ top: 0 });
        if (document.activeElement === document.body) pane.current?.focus({ preventScroll: true });
    }, [shownId]);

    const chief = dash.byId.get("chief");
    const markOf = (entry: Entry) => dash.byId.get(entry.workspace ?? "") ?? chief;
    const rest = all.length - stops.length;

    return (
        <div data-dashboard-page="needs-you" data-layout="notion" className="@container h-full overflow-y-auto @[980px]:overflow-hidden">
            <div className="grid @[980px]:h-full @[980px]:grid-cols-[minmax(340px,5fr)_minmax(0,7fr)]">
                <section
                    ref={list}
                    data-demo="needs-you-list"
                    aria-label="Everything that waits on you"
                    className="min-w-0 px-[clamp(20px,2.5cqw,40px)] pb-16 pt-4 [scrollbar-width:thin] @[980px]:overflow-y-auto"
                    onKeyDown={(event) => {
                        // The arrows walk the list, and the item under the focus comes in front.
                        if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                        const rows = [...event.currentTarget.querySelectorAll<HTMLElement>("[data-item]")];
                        const at = rows.findIndex((row) => row === document.activeElement);
                        const to = rows[at + (event.key === "ArrowDown" ? 1 : -1)];
                        if (at < 0 || !to) return;
                        event.preventDefault();
                        to.focus();
                        to.click();
                    }}
                >
                    {/* The sentence keeps its own line: beside the filter it broke in two at most widths. */}
                    <div className="flex flex-col items-start gap-2.5">
                        <p className="text-[14px]" style={{ color: n.soft }} aria-live="polite">
                            <span className="font-semibold" style={{ color: n.text }}>
                                {stops.length ? `${word(stops.length)} ${stops.length === 1 ? "agent is" : "agents are"} stopped on you.` : all.length ? "No agent is stopped on you." : "Nothing waits on you."}
                            </span>{" "}
                            {rest ? `${word(rest)} ${stops.length ? "more " : ""}${rest === 1 ? "thing" : "things"} can wait.` : all.length ? "Nothing else waits." : "Chief adds what comes up."}
                        </p>
                        <div className="flex w-full flex-wrap items-center gap-2">
                            <KindFilter value={kind} onChange={setKind} count={count} />
                            <span className="ml-auto">
                                <ProjectPicker />
                            </span>
                        </div>
                    </div>

                    {groups.map((group) => {
                        const entries = shown.filter((entry) => entry.group === group.id);
                        if (!entries.length) return null;
                        const folds = group.id === "defaults";
                        const open = !folds || unfolded;
                        return (
                            <section key={group.id} aria-label={group.name} className="mt-6">
                                <div className="flex h-7 items-center gap-2">
                                    {folds ? (
                                        <button type="button" aria-expanded={open} onClick={() => setUnfolded(!unfolded)} className={`-ml-1 flex h-7 items-center gap-1.5 rounded-[6px] pr-1.5 transition-colors duration-100 hover:bg-[var(--theme-tint)] ${focusRing}`}>
                                            <Caret open={open} />
                                            <Status tone={group.tone}>{group.name}</Status>
                                            <span className="text-[13.5px] tabular-nums" style={{ color: n.faint }}>
                                                {entries.length}
                                            </span>
                                        </button>
                                    ) : (
                                        <h3 className="flex items-center gap-2 font-normal">
                                            <Status tone={group.tone}>{group.name}</Status>
                                            <span className="text-[13.5px] tabular-nums" style={{ color: n.faint }}>
                                                {entries.length}
                                            </span>
                                        </h3>
                                    )}
                                    {folds ? (
                                        <Button small tone="ghost" className="ml-auto" onClick={takeDefaults}>
                                            Take every default
                                        </Button>
                                    ) : null}
                                </div>
                                <Fold open={open}>
                                    <ul className="mt-2.5 overflow-hidden rounded-[10px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                        <AnimatePresence initial={false}>
                                            {entries.map((entry) => (
                                                <motion.li
                                                    key={entry.id}
                                                    layout={reduced ? false : "position"}
                                                    initial={reduced ? false : { opacity: 0, height: 0 }}
                                                    animate={{ opacity: 1, height: "auto" }}
                                                    exit={reduced ? { opacity: 0 } : { opacity: 0, height: 0 }}
                                                    transition={{ duration: 0.18, ease }}
                                                    className="overflow-hidden"
                                                    style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}
                                                >
                                                    <Row entry={entry} on={current?.id === entry.id} later={later.includes(entry.id)} now={now} onPick={() => pick(entry.id)} />
                                                </motion.li>
                                            ))}
                                        </AnimatePresence>
                                    </ul>
                                </Fold>
                            </section>
                        );
                    })}

                    {cleared.length ? (
                        <section aria-label="Done today" className="mt-6">
                            <h3 className="flex h-7 items-center gap-2 font-normal">
                                <Status tone="green">Done today</Status>
                                <span className="text-[13.5px] tabular-nums" style={{ color: n.faint }}>
                                    {cleared.length}
                                </span>
                            </h3>
                            <ul data-demo="needs-you-done" className="mt-2.5 overflow-hidden rounded-[10px]" style={{ boxShadow: `inset 0 0 0 1px ${n.line}` }}>
                                {cleared.map((item) => (
                                    <li key={item.id} className="group flex min-h-[52px] items-center gap-3 px-3.5 py-2 transition-colors duration-100 hover:bg-[var(--theme-tint)]" style={{ boxShadow: `inset 0 -1px 0 ${n.line}` }}>
                                        <span className="flex size-7 shrink-0 items-center justify-center">
                                            <Ticked />
                                        </span>
                                        <span className="min-w-0 flex-1">
                                            <span className="block truncate text-[14px] line-through decoration-[color-mix(in_srgb,var(--theme-soft)_60%,transparent)]" style={{ color: n.soft }} title={item.title}>
                                                {item.title}
                                            </span>
                                            <span className="mt-0.5 block truncate text-[13px]" style={{ color: n.faint }}>
                                                {doneWords(item)}
                                            </span>
                                        </span>
                                        {item.item ? (
                                            <Button small tone="ghost" className="opacity-0 focus-visible:opacity-100 group-hover:opacity-100" onClick={() => reopen(item)}>
                                                Reopen
                                            </Button>
                                        ) : null}
                                    </li>
                                ))}
                            </ul>
                        </section>
                    ) : null}
                </section>

                <section
                    ref={pane}
                    tabIndex={-1}
                    data-demo="needs-you-item"
                    aria-label={current ? current.title : "Nothing waits on you"}
                    className="@container min-w-0 scroll-mt-2 px-[clamp(20px,2.5cqw,32px)] pb-16 pt-4 shadow-[inset_0_1px_0_var(--theme-line)] outline-none [scrollbar-width:thin] @[980px]:overflow-y-auto @[980px]:shadow-[inset_1px_0_0_var(--theme-line)]"
                    onKeyDown={(event) => {
                        if (event.defaultPrevented || !keys.current) return;
                        if (keys.current(event)) event.preventDefault();
                    }}
                >
                    <AnimatePresence
                        mode="wait"
                        initial={false}
                        onExitComplete={() => {
                            // The button that answered left with its item: the column takes the keys, so Enter and Escape go on.
                            if (document.activeElement === document.body) pane.current?.focus({ preventScroll: true });
                        }}
                    >
                        {current ? (
                            <motion.div key={current.id} initial={reduced ? false : { opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: reduced ? 0 : 0.14, ease }} className="max-w-[780px]">
                                <Front entry={current} agent={markOf(current)} dash={dash} now={now} keys={keys} onLater={() => setAside(current)} onClear={(how, by) => clear(current, how, by)} onFreed={(agent, how) => setCleared((before) => [{ id: agent.id, title: failureOf(agent).title, by: "engine", how, at: clockNow() }, ...before])} />
                            </motion.div>
                        ) : (
                            <motion.div key="empty" initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: reduced ? 0 : 0.14, ease }} className="flex h-full min-h-[320px] flex-col items-center justify-center text-center">
                                <CircleCheck size={28} strokeWidth={stroke} style={{ color: tones.green.dot }} aria-hidden />
                                <p className="mt-3 text-[16px] font-semibold" style={{ color: n.text }}>
                                    {kind === "all" ? "Nothing waits on you" : "Nothing of this kind waits"}
                                </p>
                                <p className="mt-1 max-w-[380px] text-[14px] leading-[1.55]" style={{ color: n.soft }}>
                                    {dash.running.length ? `${word(dash.running.length)} ${dash.running.length === 1 ? "agent keeps" : "agents keep"} working. Chief adds here what they need from you.` : "Chief adds here what the agents need from you."}
                                </p>
                                {kind === "all" ? null : (
                                    <Button small className="mt-4" onClick={() => setKind("all")}>
                                        Show everything
                                    </Button>
                                )}
                            </motion.div>
                        )}
                    </AnimatePresence>
                </section>
            </div>
        </div>
    );
}

// The list ------------------------------------------------------------------------------------------------------------

function Row({ entry, on, later, now, onPick }: { entry: Entry; on: boolean; later: boolean; now: number; onPick: () => void }) {
    const workspace = workspaceById.get(entry.workspace ?? "");
    const project = projectOfWorkspace(useProjects(), entry.workspace);
    const stops = entry.group === "stops";
    return (
        <button
            type="button"
            data-item={entry.id}
            aria-current={on || undefined}
            onClick={onPick}
            className={`flex w-full items-start gap-3 px-3.5 py-2.5 text-left transition-colors duration-100 ${focusRing} ${on ? "bg-[color-mix(in_srgb,var(--theme-accent)_12%,transparent)]" : "hover:bg-[var(--theme-tint)]"}`}
        >
            <KindIcon entry={entry} />
            <span className="min-w-0 flex-1">
                <span className="line-clamp-2 text-[14px] font-medium leading-[1.4]" style={{ color: later ? n.soft : n.text }}>
                    {entry.title}
                </span>
                <span className="mt-0.5 flex min-w-0 items-center gap-1.5 text-[13px]" style={{ color: n.soft }}>
                    {project ? <ProjectMark project={project} size={13} /> : null}
                    <span className="truncate">{[project?.name, workspace?.title ?? entry.project].filter(Boolean).join(", ")}</span>
                </span>
            </span>
            <span className="shrink-0 pt-px text-[13px] tabular-nums" style={{ color: stops && !later ? tones.orange.dot : n.soft }}>
                {later ? <Tag>Later</Tag> : fmt.span(now - entry.since)}
            </span>
        </button>
    );
}

// The item in front ---------------------------------------------------------------------------------------------------

type FrontProps = { entry: Entry; agent: DashAgent | undefined; dash: Dashboard; now: number; keys: KeysRef; onLater: () => void; onClear: Clear; onFreed: (agent: DashAgent, how: string) => void };

function Front({ entry, agent, dash, now, keys, onLater, onClear, onFreed }: FrontProps) {
    const workspace = workspaceById.get(entry.workspace ?? "");
    const host = workspace ? hosts[workspace.host].name : hosts.home.name;
    const project = entry.project;
    const look = lookOf(entry);
    const waited = fmt.span(now - entry.since);
    const where = workspace ? `${project}, on ${host}` : `${project}, from ${entry.item?.kind === "decide" ? "a list of decisions" : "the tasks only you can do"}`;
    return (
        <>
            <header className="flex items-start gap-3">
                {agent ? (
                    <span className="shrink-0">
                        <AgentMark agent={agent} size={32} />
                    </span>
                ) : null}
                <div className="min-w-0 flex-1">
                    <h2 className="text-[18px] font-semibold leading-[1.3] tracking-[-0.01em]" style={{ color: n.text }}>
                        {entry.title}
                    </h2>
                    <p className="mt-1 text-[13.5px]" style={{ color: n.soft }}>
                        {workspace ? (
                            <button
                                type="button"
                                title="Open the workspace"
                                onClick={() => {
                                    dash.open(workspace.id);
                                    setHomeMode(false);
                                }}
                                className={`rounded-[3px] underline decoration-[color-mix(in_srgb,var(--theme-text)_25%,transparent)] underline-offset-[3px] transition-colors duration-100 hover:bg-[var(--theme-tint)] hover:decoration-[color-mix(in_srgb,var(--theme-text)_60%,transparent)] ${focusRing}`}
                                style={{ color: n.text }}
                            >
                                {workspace.title}
                            </button>
                        ) : (
                            <span style={{ color: n.text }}>Chief</span>
                        )}
                        , {where}
                    </p>
                </div>
                <Button small tone="ghost" title="Set it aside until tomorrow at 9:00" onClick={onLater}>
                    Later
                </Button>
            </header>
            <p className="mt-3.5 flex flex-wrap items-center gap-x-2 gap-y-1 text-[13.5px]" style={{ color: n.soft }}>
                {entry.live ? <Status tone={look.tone}>{entry.live.status === "failed" ? "Failed" : "Needs you"}</Status> : <Tag tone={look.tone}>{look.label}</Tag>}
                <span>{entry.live ? `The agent is stopped on this, for ${waited}.` : `Waiting for ${waited}. ${sentence(entry.cost)}`}</span>
            </p>
            <div className="mt-5">
                {entry.live ? (
                    entry.live.status === "waiting" ? (
                        <Ask agent={entry.live} dash={dash} keys={keys} onClear={onClear} />
                    ) : (
                        <Failure key={entry.id} agent={entry.live} dash={dash} keys={keys} onLater={onLater} onClear={onClear} />
                    )
                ) : entry.item?.kind === "decide" ? (
                    <Decision key={entry.id} item={entry.item} chat={workspace?.title} keys={keys} onLater={onLater} onClear={onClear} />
                ) : entry.item?.kind === "test" ? (
                    <Trial key={entry.id} item={entry.item} host={host} chat={workspace?.title ?? "Chief"} keys={keys} onClear={onClear} />
                ) : entry.item?.kind === "do" ? (
                    <Task key={entry.id} item={entry.item} dash={dash} keys={keys} onLater={onLater} onClear={onClear} onFreed={onFreed} />
                ) : null}
            </div>
            {entry.live ? <Before agent={entry.live} /> : null}
        </>
    );
}

type Scope = "once" | "timed" | "always";
const scopes: { id: Scope; label: string }[] = [
    { id: "once", label: "Just once" },
    { id: "timed", label: "1 hour" },
    { id: "always", label: "Always" },
];

/** A command to allow: what it runs and where, what happens after, for how long the yes holds, Allow and Deny. */
function Ask({ agent, dash, keys, onClear }: { agent: DashAgent; dash: Dashboard; keys: KeysRef; onClear: Clear }) {
    const [scope, setScope] = useState<Scope>("once");
    const ask = agent.ask;
    const mac = hosts[ask?.host ?? agent.host].name;
    const command = ask?.command ?? ask?.title ?? agent.name;
    const answer = (allow: boolean) => {
        if (!allow) {
            dash.deny(agent.id);
            return onClear("Denied");
        }
        dash.allow(agent.id);
        if (scope === "timed") say(`Allowed for 1 hour on ${mac}: ${command}`);
        if (scope === "always") say(`Always allowed on ${mac}: ${command}`);
        onClear(scope === "timed" ? "Allowed for 1 hour" : scope === "always" ? "Always allowed" : "Allowed once");
    };
    useKeys(keys, (event) => {
        if (typing(event) || !plain(event)) return false;
        if (event.key === "Escape") {
            answer(false);
            return true;
        }
        if (event.key === "Enter" && !onControl(event)) {
            answer(true);
            return true;
        }
        if (event.key === "ArrowLeft" || event.key === "ArrowRight") {
            const at = scopes.findIndex((item) => item.id === scope) + (event.key === "ArrowRight" ? 1 : -1);
            setScope(scopes[(at + scopes.length) % scopes.length].id);
            return true;
        }
        return false;
    });
    if (!ask) return null;
    const then = happens[agent.id] ?? [];
    return (
        <div data-demo="needs-you-ask">
            <Callout
                tone="orange"
                icon={<Hand size={18} strokeWidth={stroke} />}
                actions={
                    <>
                        <Segmented label="How long" options={scopes} value={scope} onChange={setScope} />
                        <Button tone="primary" aria-keyshortcuts="Enter" title="Enter" onClick={() => answer(true)}>
                            {scope === "once" ? "Allow once" : scope === "always" ? "Allow always" : "Allow for 1 hour"}
                        </Button>
                        <Button aria-keyshortcuts="Escape" title="Escape" onClick={() => answer(false)}>
                            Deny
                        </Button>
                    </>
                }
            >
                <p className="font-medium">
                    {ask.title} on {mac}
                </p>
                <p className="mt-0.5" style={{ color: n.soft }}>
                    {ask.question}
                </p>
                {ask.command ? (
                    <p className={`mt-2.5 rounded-[6px] px-3 py-2 ${mono} text-[12.5px] [overflow-wrap:anywhere]`} style={{ background: codeWash, color: n.text }}>
                        <span className="select-none" style={{ color: tones.orange.dot }}>
                            ${" "}
                        </span>
                        {ask.command}
                    </p>
                ) : null}
                {then.length ? (
                    <ul className="mt-2.5 grid gap-1 text-[13.5px]" style={{ color: n.soft }} aria-label="What will happen">
                        {then.map((line) => (
                            <li key={line} className="flex gap-2.5">
                                <span aria-hidden className="mt-[9px] size-[4px] shrink-0 rounded-full" style={{ background: n.soft }} />
                                {line}
                            </li>
                        ))}
                    </ul>
                ) : null}
            </Callout>
        </div>
    );
}

function Failure({ agent, dash, keys, onLater, onClear }: { agent: DashAgent; dash: Dashboard; keys: KeysRef; onLater: () => void; onClear: Clear }) {
    const failure = failureOf(agent);
    const answer = (said: Answer) => {
        if ("option" in said && said.option === "aside") {
            dash.dismiss(agent.id);
            return onClear("Set aside");
        }
        dash.retry(agent.id);
        if ("text" in said) say(`Sent to ${agent.name}, which tries again: ${said.text}`);
        onClear("text" in said ? `You said: ${said.text}` : "It tries again");
    };
    return (
        <Choice
            tone="red"
            icon={<CircleAlert size={18} strokeWidth={stroke} />}
            question={failure.question}
            options={failure.options}
            keys={keys}
            onLater={onLater}
            onAnswer={answer}
            lead={
                <>
                    <p className="font-medium">It stopped on an error</p>
                    {agent.error ? (
                        <p className={`mt-2 rounded-[6px] px-3 py-2 ${mono} text-[12.5px] [overflow-wrap:anywhere]`} style={{ background: codeWash, color: n.text }}>
                            {agent.error}
                        </p>
                    ) : null}
                    <p className="mt-2" style={{ color: n.soft }}>
                        {failure.question}
                    </p>
                </>
            }
        />
    );
}

function Decision({ item, chat, keys, onLater, onClear }: { item: Decide; chat: string | undefined; keys: KeysRef; onLater: () => void; onClear: Clear }) {
    const answer = (said: Answer) => {
        const words = "text" in said ? said.text : (item.options.find((option) => option.id === said.option)?.title ?? said.option);
        say(chat ? `Sent to the chat ${chat}: ${words}` : `Chief wrote your answer into docs/TODO.md: ${words}`);
        onClear("text" in said ? `You said: ${words}` : words);
    };
    return (
        <Choice
            tone="orange"
            icon={<Hand size={18} strokeWidth={stroke} />}
            question={item.question}
            options={item.options}
            pick={item.pick}
            links={item.links}
            keys={keys}
            onLater={onLater}
            onAnswer={answer}
            lead={
                <>
                    <p className="font-medium">{item.question}</p>
                    <p className="mt-0.5 text-[13.5px]" style={{ color: n.soft }}>
                        {item.from}
                    </p>
                </>
            }
        />
    );
}

/** A question with its options, the proposal marked, and room for the owner's own words. Versions show as pictures. */
function Choice({ tone, icon, lead, question, options, pick, links, keys, onLater, onAnswer }: { tone: Tone; icon: ReactNode; lead: ReactNode; question: string; options: Option[]; pick?: boolean; links?: Link[]; keys: KeysRef; onLater: () => void; onAnswer: (answer: Answer) => void }) {
    const [text, setText] = useState("");
    const field = useRef<HTMLInputElement>(null);
    const proposed = options.find((option) => option.proposed);
    const send = () => {
        if (text.trim()) onAnswer({ text: text.trim() });
    };
    useKeys(keys, (event) => {
        if (typing(event) || !plain(event)) return false;
        if (event.key === "Escape") {
            onLater();
            return true;
        }
        if (/^[1-9]$/.test(event.key)) {
            const at = Number(event.key) - 1;
            if (at < options.length) onAnswer({ option: options[at].id });
            else if (at === options.length) field.current?.focus();
            else return false;
            return true;
        }
        if (event.key === "Enter" && !onControl(event) && proposed) {
            onAnswer({ option: proposed.id });
            return true;
        }
        return false;
    });
    const number = (at: number) => (
        <span aria-hidden className="flex size-5 shrink-0 items-center justify-center rounded-[4px] text-[12px] tabular-nums" style={{ color: n.soft, boxShadow: `inset 0 0 0 1px ${n.line}` }}>
            {at + 1}
        </span>
    );
    return (
        <div data-demo="needs-you-choice">
            <Callout tone={tone} icon={icon}>
                {lead}
                {links?.length ? (
                    <div className="mt-3 flex flex-wrap items-center gap-2">
                        {links.map((link) => (
                            <OpenLink key={link.address} link={link} host={hosts.home.name} bare />
                        ))}
                    </div>
                ) : null}
                {pick ? (
                    <div role="group" aria-label={question} className="mt-3.5 grid grid-cols-2 gap-2 @[560px]:grid-cols-3">
                        {options.map((option, at) => (
                            <button key={option.id} type="button" aria-keyshortcuts={String(at + 1)} onClick={() => onAnswer({ option: option.id })} className={`rounded-[8px] p-1.5 text-left transition-colors duration-100 hover:bg-[var(--theme-tint)] ${focusRing}`}>
                                <span className="relative block aspect-[16/10] overflow-hidden rounded-[6px]" style={{ boxShadow: `0 0 0 1px ${n.line}` }}>
                                    {option.picture ? <Drawing picture={option.picture} /> : <Sketch />}
                                    {option.proposed ? (
                                        <span className="absolute right-1.5 top-1.5">
                                            <Tag>Proposed</Tag>
                                        </span>
                                    ) : null}
                                </span>
                                <span className="mt-2 flex items-center gap-2 px-0.5">
                                    {number(at)}
                                    <span className="min-w-0 truncate text-[14px] font-medium" style={{ color: n.text }}>
                                        {option.title}
                                    </span>
                                </span>
                            </button>
                        ))}
                    </div>
                ) : (
                    <ul role="group" aria-label={question} className="mt-3">
                        {options.map((option, at) => (
                            <li key={option.id} style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}>
                                <button type="button" aria-keyshortcuts={String(at + 1)} onClick={() => onAnswer({ option: option.id })} className={`-mx-2 flex w-[calc(100%+16px)] items-center gap-3 rounded-[6px] px-2 py-2 text-left transition-colors duration-100 hover:bg-[var(--theme-tint)] ${focusRing}`}>
                                    {number(at)}
                                    <span className="min-w-0 flex-1">
                                        <span className="block text-[14px] font-medium" style={{ color: n.text }}>
                                            {option.title}
                                        </span>
                                        {option.summary ? (
                                            <span className="block text-[13.5px]" style={{ color: n.soft }}>
                                                {option.summary}
                                            </span>
                                        ) : null}
                                    </span>
                                    {option.proposed ? <Tag>Proposed</Tag> : null}
                                </button>
                            </li>
                        ))}
                    </ul>
                )}
                <form
                    className={`flex items-center gap-3 py-1.5 ${pick ? "mt-3" : ""}`}
                    style={{ boxShadow: `inset 0 1px 0 ${n.line}` }}
                    onSubmit={(event) => {
                        event.preventDefault();
                        send();
                    }}
                >
                    {number(options.length)}
                    <input
                        ref={field}
                        type="text"
                        autoComplete="off"
                        enterKeyHint="send"
                        value={text}
                        onChange={(event) => setText(event.target.value)}
                        onKeyDown={(event) => {
                            if (event.key === "Escape") {
                                event.preventDefault();
                                setText("");
                                event.currentTarget.blur();
                            }
                        }}
                        placeholder="Or say it in your own words"
                        aria-label={`Your own words: ${question}`}
                        aria-keyshortcuts={String(options.length + 1)}
                        className="h-7 min-w-0 flex-1 bg-transparent text-[14px] outline-none placeholder:text-[var(--theme-faint)]"
                        style={{ color: n.text }}
                    />
                    <button type="submit" aria-label="Send" title="Send" disabled={!text.trim()} className={`flex size-7 shrink-0 items-center justify-center rounded-[6px] transition-colors duration-100 hover:bg-[var(--theme-press)] disabled:pointer-events-none disabled:opacity-35 ${focusRing}`} style={{ color: text.trim() ? n.accent : n.soft }}>
                        <SendHorizontal size={15} strokeWidth={stroke} />
                    </button>
                </form>
            </Callout>
        </div>
    );
}

/** The apps the engine started in this session, by address: their link then opens at once. */
const started = new Set<string>();

/** A link to a page of the workspace's own running app. The engine starts the app first when it is not running. */
function OpenLink({ link, host, bare }: { link: Link; host: string; /** Without the address after the button. */ bare?: boolean }) {
    const [state, setState] = useState<"idle" | "starting" | "running">(link.start && !started.has(link.address) ? "idle" : "running");
    const open = () => {
        if (state === "starting") return;
        if (state === "running") return say(`Opened ${link.address} in your browser`);
        setState("starting");
        setTimeout(() => {
            started.add(link.address);
            setState("running");
            say(`The app runs on ${host}. Opened ${link.address}`);
        }, 1600);
    };
    return (
        <span className="flex min-w-0 items-center gap-2.5">
            <Button small icon={state === "starting" ? undefined : state === "idle" ? Play : ArrowUpRight} aria-busy={state === "starting" || undefined} onClick={open}>
                {state === "starting" ? (
                    <>
                        <Spinner size={11} label="" />
                        Starting the app on {host}
                    </>
                ) : (
                    `${state === "idle" ? "Start and open" : "Open"} ${link.label}`
                )}
            </Button>
            {bare ? null : (
                <span className={`truncate ${mono} text-[12.5px]`} style={{ color: n.soft }}>
                    {link.address.replace("http://", "")}
                </span>
            )}
        </span>
    );
}

/** Work that is done and needs the owner's eyes: the page, what to check, the steps, what to expect, Works or not. */
function Trial({ item, host, chat, keys, onClear }: { item: Test; host: string; chat: string; keys: KeysRef; onClear: Clear }) {
    const [noting, setNoting] = useState(false);
    const [note, setNote] = useState("");
    const [tried, setTried] = useState<"idle" | "running" | "done">("idle");
    const works = () => {
        say(`Tested by you: ${item.title}`);
        onClear("Works");
    };
    const send = () => {
        if (!note.trim()) return;
        say(`Sent to the chat ${chat}, which starts again: ${note.trim()}`);
        onClear(`Does not work: ${note.trim()}`);
    };
    const tryIt = () => {
        setTried("running");
        setTimeout(() => setTried("done"), 1400);
    };
    useKeys(keys, (event) => {
        if (typing(event)) return false;
        if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
            works();
            return true;
        }
        if (event.key === "Escape" && plain(event)) {
            setNoting(true);
            return true;
        }
        return false;
    });
    return (
        <div data-demo="needs-you-test">
            <Callout
                tone="blue"
                icon={<FlaskConical size={18} strokeWidth={stroke} />}
                actions={
                    noting ? (
                        <>
                            <Button tone="primary" disabled={!note.trim()} aria-keyshortcuts="Meta+Enter Control+Enter" title="Command Enter" onClick={send}>
                                Send the note
                            </Button>
                            <Button tone="ghost" onClick={() => setNoting(false)}>
                                Cancel
                            </Button>
                        </>
                    ) : (
                        <>
                            <Button tone="primary" aria-keyshortcuts="Meta+Enter Control+Enter" title="Command Enter" onClick={works}>
                                Works
                            </Button>
                            <Button aria-keyshortcuts="Escape" title="Escape" onClick={() => setNoting(true)}>
                                Does not work
                            </Button>
                        </>
                    )
                }
            >
                <p className="font-medium">{item.what}</p>
                {item.links.length || item.tryIt ? (
                    <div className="mt-3 flex flex-wrap items-center gap-x-4 gap-y-2">
                        {item.links.map((link) => (
                            <OpenLink key={link.address} link={link} host={host} />
                        ))}
                        {item.tryIt ? (
                            <span className="flex min-w-0 items-center gap-2.5">
                                <Button small icon={tried === "running" ? undefined : Play} aria-busy={tried === "running" || undefined} onClick={() => tried !== "running" && tryIt()}>
                                    {tried === "running" ? (
                                        <>
                                            <Spinner size={11} label="" />
                                            Running on {host}
                                        </>
                                    ) : tried === "done" ? (
                                        "Try it again"
                                    ) : (
                                        "Try it"
                                    )}
                                </Button>
                                <span className={`truncate ${mono} text-[12.5px]`} style={{ color: n.soft }}>
                                    {item.tryIt.command}
                                </span>
                            </span>
                        ) : null}
                    </div>
                ) : null}
                {item.tryIt && tried === "done" ? (
                    <div className="mt-3">
                        <p className="text-[13px]" style={{ color: n.soft }}>
                            Answered on {host}
                        </p>
                        <pre className={`mt-1 whitespace-pre-wrap rounded-[6px] px-3 py-2 ${mono} text-[12.5px] leading-[19px]`} style={{ background: codeWash, color: n.text }}>
                            {item.tryIt.output}
                        </pre>
                    </div>
                ) : null}
                {noting ? (
                    <label
                        className="mt-3.5 block"
                        onKeyDown={(event) => {
                            // The note keeps its own keys: Escape closes it, Command Enter sends it.
                            if (event.key === "Escape") {
                                event.preventDefault();
                                event.stopPropagation();
                                setNoting(false);
                            } else if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
                                event.preventDefault();
                                event.stopPropagation();
                                send();
                            }
                        }}
                    >
                        <span className="block text-[14px] font-medium">What is wrong?</span>
                        <textarea
                            autoFocus
                            rows={3}
                            value={note}
                            placeholder="The second chart stays empty when…"
                            onChange={(event) => setNote(event.target.value)}
                            className="mt-1.5 block w-full resize-y rounded-[6px] px-2.5 py-2 text-[14px] leading-[1.5] shadow-[inset_0_0_0_1px_var(--theme-line)] outline-none placeholder:text-[var(--theme-faint)] focus:shadow-[inset_0_0_0_1px_color-mix(in_srgb,var(--theme-accent)_70%,transparent),0_0_0_2px_color-mix(in_srgb,var(--theme-accent)_25%,transparent)]"
                            style={{ background: "rgba(0,0,0,0.16)", color: n.text }}
                        />
                        <span className="mt-1.5 block text-[13px]" style={{ color: n.soft }}>
                            Your note goes into the chat {chat}, and that chat starts again at once.
                        </span>
                    </label>
                ) : null}
            </Callout>

            <div className="mt-5">
                <Facts rows={[["Checks", item.checks.join(", ")], ...(item.account ? ([["Account", item.account]] as [string, string][]) : []), ["Runs on", host]]} />
            </div>

            <div className={`mt-7 grid gap-x-8 gap-y-7 ${item.picture ? "@[620px]:grid-cols-[minmax(0,1fr)_minmax(220px,260px)]" : ""}`}>
                <div className="min-w-0">
                    <Heading className="mt-0">How to test it</Heading>
                    <Steps steps={item.steps.map((text) => ({ text }))} />
                </div>
                {item.picture ? (
                    <figure className="min-w-0">
                        <Heading className="mt-0">What to expect</Heading>
                        <div className="mt-3 aspect-[16/10] overflow-hidden rounded-[8px]" style={{ boxShadow: `0 0 0 1px ${n.line}` }}>
                            <Drawing picture={item.picture} />
                        </div>
                        <figcaption className="mt-1.5 text-[13px]" style={{ color: n.faint }}>
                            The agent&apos;s own screenshot
                        </figcaption>
                    </figure>
                ) : null}
            </div>
        </div>
    );
}

/** A step only the owner can do: the steps, a copy button on every command, and Done, which the engine checks by itself. */
function Task({ item, dash, keys, onLater, onClear, onFreed }: { item: Do; dash: Dashboard; keys: KeysRef; onLater: () => void; onClear: Clear; onFreed: FrontProps["onFreed"] }) {
    const [checking, setChecking] = useState(false);
    const done = () => {
        if (checking) return;
        setChecking(true);
        setTimeout(() => {
            const freed = dash.byId.get(item.frees ?? "");
            if (freed?.status === "failed") {
                // Its cause is gone: the agent that was stopped on it goes on by itself.
                dash.retry(freed.id);
                onFreed(freed, "Its cause is gone, it tries again");
                say(`Checked: ${item.check.ok}. ${freed.name} tries again`);
            } else say(`Checked: ${item.check.ok}`);
            onClear("Done");
        }, 1500);
    };
    useKeys(keys, (event) => {
        if (typing(event)) return false;
        if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
            done();
            return true;
        }
        if (event.key === "Escape" && plain(event)) {
            onLater();
            return true;
        }
        return false;
    });
    return (
        <div data-demo="needs-you-task" data-kind="do">
            <Callout
                tone="purple"
                icon={<ListTodo size={18} strokeWidth={stroke} />}
                actions={
                    <>
                        <Button tone="primary" aria-disabled={checking || undefined} aria-keyshortcuts="Meta+Enter Control+Enter" title="Command Enter" onClick={done}>
                            {checking ? (
                                <>
                                    <Spinner size={11} label="" />
                                    Checking
                                </>
                            ) : (
                                "Done"
                            )}
                        </Button>
                        <span className="ml-1 text-[13.5px]" style={{ color: n.soft }} aria-live="polite">
                            {checking ? `${item.check.doing}…` : "The engine then looks by itself, and keeps it open if the check fails."}
                        </span>
                    </>
                }
            >
                <p className="font-medium">Only you can do this</p>
                <p className="mt-0.5" style={{ color: n.soft }}>
                    {item.why}
                </p>
                <div className="mt-1">
                    <Steps steps={item.steps} />
                </div>
            </Callout>
        </div>
    );
}

/** Steps as a Notion numbered list, each command in a code line with its copy button. */
function Steps({ steps }: { steps: { text: string; command?: string }[] }) {
    return (
        <ol className="mt-2.5 grid gap-2 text-[14.5px] leading-[1.55]">
            {steps.map((step, index) => (
                <li key={step.text} className="grid grid-cols-[22px_minmax(0,1fr)]">
                    <span className="tabular-nums" style={{ color: n.soft }}>
                        {index + 1}.
                    </span>
                    <div className="min-w-0">
                        <p style={{ color: n.text }}>{step.text}</p>
                        {step.command ? <CommandLine command={step.command} /> : null}
                    </div>
                </li>
            ))}
        </ol>
    );
}

function CommandLine({ command }: { command: string }) {
    const copy = () =>
        navigator.clipboard.writeText(command).then(
            () => say("Copied"),
            (error: unknown) => say(`Could not copy: ${error instanceof Error ? error.message : String(error)}`),
        );
    return (
        <div className={`mt-1.5 flex items-center gap-2 rounded-[6px] py-1 pl-3 pr-1 ${mono} text-[12.5px]`} style={{ background: codeWash, color: n.text }}>
            <span className="select-none" style={{ color: n.soft }}>
                $
            </span>
            <span className="min-w-0 flex-1 truncate">{command}</span>
            <button type="button" aria-label={`Copy ${command}`} title="Copy" onClick={copy} className={`flex size-7 shrink-0 items-center justify-center rounded-[5px] transition-colors duration-100 hover:bg-[var(--theme-press)] hover:text-[var(--theme-text)] ${focusRing}`} style={{ color: n.soft }}>
                <Copy size={14} strokeWidth={stroke} />
            </button>
        </div>
    );
}

/** What a step printed: the lines after its command, or all it says. */
const printed = (output = "") => (output.startsWith("$ ") ? output.split("\n").slice(1) : output.split("\n")).join(", ");

/** What the agent did just before it stopped: the proof at hand, and the way to its whole run. */
function Before({ agent }: { agent: DashAgent }) {
    const steps = agent.steps.filter((step) => step.state === "done" || step.state === "failed").slice(-3);
    if (!steps.length) return null;
    return (
        <div className="mt-8">
            <div className="flex items-center gap-3">
                <Heading className="mt-0">{agent.status === "waiting" ? "Before it asked" : "Before it stopped"}</Heading>
                <Button
                    small
                    tone="ghost"
                    className="ml-auto"
                    onClick={() => {
                        selectAgent(agent.id);
                        setDashboardPage("agents");
                    }}
                >
                    See its whole run
                </Button>
            </div>
            <ul className="mt-2">
                {steps.map((step) => (
                    <li key={step.id} className="flex items-baseline gap-2.5 py-1.5 text-[14px]">
                        <span className="relative top-[2px] shrink-0" style={{ color: n.soft }}>
                            <ToolMark tool={step.tool} size={14} />
                        </span>
                        <span className="shrink-0" style={{ color: n.text }}>
                            {step.label}
                        </span>
                        <span className="min-w-0 flex-1 truncate text-right text-[13.5px]" style={{ color: step.state === "failed" ? tones.red.dot : n.soft }}>
                            {printed(step.output)}
                        </span>
                    </li>
                ))}
            </ul>
        </div>
    );
}

// What to expect: a drawing of the agent's screenshot ------------------------------------------------------------------

const ink = (percent: number) => `color-mix(in srgb, var(--theme-text) ${percent}%, transparent)`;
const glow = (percent: number) => `color-mix(in srgb, var(--theme-accent) ${percent}%, transparent)`;

/** The two designs wear their own colors, as their screenshots would. */
const designs: Record<"riviera" | "sorbet", { window: string; side: string; sheet: string; ink: string; accent: string }> = {
    riviera: { window: "#EFE9DD", side: "#E4DCCB", sheet: "#FBF8F2", ink: "#3A3833", accent: "#3D6FB4" },
    sorbet: { window: "#F6E4E2", side: "#F0D2D3", sheet: "#FFF8F5", ink: "#4A3A3D", accent: "#D9667F" },
};

/** An option with no picture of its own: a page drawn in faint lines. */
function Sketch() {
    return (
        <span aria-hidden className="flex size-full flex-col gap-[8%] px-[10%] py-[10%]" style={{ background: ink(4) }}>
            <span className="h-[9%] w-[46%] rounded-full" style={{ background: ink(26) }} />
            <span className="h-[6%] w-[84%] rounded-full" style={{ background: ink(14) }} />
            <span className="h-[6%] w-[72%] rounded-full" style={{ background: ink(14) }} />
            <span className="h-[6%] w-[40%] rounded-full" style={{ background: ink(14) }} />
            <span className="mt-auto h-[7%] w-full overflow-hidden rounded-full" style={{ background: ink(10) }}>
                <span className="block h-full w-[35%] rounded-full" style={{ background: glow(70) }} />
            </span>
        </span>
    );
}

function Drawing({ picture }: { picture: Picture }) {
    if (picture === "riviera" || picture === "sorbet") {
        const look = designs[picture];
        const tint = (percent: number) => `color-mix(in srgb, ${look.ink} ${percent}%, transparent)`;
        return (
            <span aria-hidden className="flex size-full gap-[3%] p-[4%]" style={{ background: look.window }}>
                <span className="flex w-[22%] flex-col gap-[7%] rounded-[3px] p-[5%]" style={{ background: look.side }}>
                    {[70, 90, 60, 80, 50].map((width, index) => (
                        <span key={width} className="h-[5%] rounded-full" style={{ width: `${width}%`, background: index === 1 ? look.accent : tint(26) }} />
                    ))}
                </span>
                <span className="flex flex-1 flex-col gap-[6%] rounded-[3px] px-[7%] py-[6%]" style={{ background: look.sheet }}>
                    <span className="h-[5%] w-[46%] self-end rounded-full" style={{ background: tint(30) }} />
                    <span className="h-[5%] w-[82%] rounded-full" style={{ background: tint(20) }} />
                    <span className="h-[5%] w-[64%] rounded-full" style={{ background: tint(20) }} />
                    <span className="flex h-[22%] w-[88%] items-end justify-end gap-[4%] rounded-[3px] p-[4%]" style={{ boxShadow: `inset 0 0 0 1px ${tint(16)}` }}>
                        <span className="h-[38%] w-[16%] rounded-[2px]" style={{ background: tint(16) }} />
                        <span className="h-[38%] w-[16%] rounded-[2px]" style={{ background: look.accent }} />
                    </span>
                    <span className="mt-auto h-[16%] w-full rounded-[3px]" style={{ boxShadow: `inset 0 0 0 1px ${tint(18)}` }} />
                </span>
                <span className="flex w-[24%] flex-col gap-[7%] rounded-[3px] p-[5%]" style={{ background: look.sheet }}>
                    {[80, 55, 70].map((width) => (
                        <span key={width} className="h-[5%] rounded-full" style={{ width: `${width}%`, background: tint(22) }} />
                    ))}
                </span>
            </span>
        );
    }
    if (picture === "charts")
        return (
            <span aria-hidden className="flex size-full flex-col gap-[7%] p-[7%]" style={{ background: ink(4) }}>
                <span className="h-[7%] w-[34%] rounded-full" style={{ background: ink(30) }} />
                <span className="grid flex-1 grid-cols-3 gap-[5%]">
                    {[
                        [40, 55, 48, 70, 62, 86],
                        [30, 42, 38, 52, 64, 60],
                        [62, 58, 70, 66, 78, 92],
                    ].map((bars, chart) => (
                        <span key={bars.join()} className="flex flex-col gap-[8%] rounded-[4px] p-[10%]" style={{ background: ink(5), boxShadow: `inset 0 0 0 1px ${ink(8)}` }}>
                            <span className="h-[9%] w-[60%] rounded-full" style={{ background: ink(22) }} />
                            <span className="flex flex-1 items-end gap-[8%]">
                                {bars.map((height, index) => (
                                    <span key={`${height}-${index}`} className="flex-1 rounded-[1.5px]" style={{ height: `${height}%`, background: glow(index === bars.length - 1 ? 95 : chart === 1 ? 38 : 55) }} />
                                ))}
                            </span>
                        </span>
                    ))}
                </span>
            </span>
        );
    if (picture === "sizes")
        return (
            <span aria-hidden className="flex size-full items-end justify-center gap-[7%] p-[9%]" style={{ background: ink(4) }}>
                {[
                    [22, "160"],
                    [34, "640"],
                    [52, "1,280"],
                ].map(([size, label]) => (
                    <span key={label} className="flex flex-col items-center gap-[6px]" style={{ width: `${size}%` }}>
                        <span className="relative block aspect-square w-full overflow-hidden rounded-[4px]" style={{ background: glow(26), boxShadow: `inset 0 0 0 1px ${ink(10)}` }}>
                            <span className="absolute right-[18%] top-[16%] size-[16%] rounded-full" style={{ background: glow(90) }} />
                            <span className="absolute -bottom-[30%] -left-[12%] size-[72%] rotate-45 rounded-[12%]" style={{ background: glow(62) }} />
                            <span className="absolute -bottom-[38%] right-[-8%] size-[64%] rotate-45 rounded-[12%]" style={{ background: glow(44) }} />
                        </span>
                        <span className="text-[10px] tabular-nums leading-none" style={{ color: n.soft }}>
                            {label}
                        </span>
                    </span>
                ))}
            </span>
        );
    return (
        <span aria-hidden className="flex size-full flex-col justify-center gap-[6%] px-[9%] py-[8%]" style={{ background: ink(4) }}>
            {[
                [1, 78, "2,410", true],
                [1, 64, "2,410", true],
                [3, 70, "2,180", false],
                [4, 52, "1,960", false],
            ].map(([rank, width, score, tied], index) => (
                <span key={index} className="flex h-[17%] items-center gap-[5%] rounded-[4px] px-[5%]" style={{ background: tied ? glow(16) : ink(5) }}>
                    <span className="w-[7%] text-[11px] font-medium tabular-nums leading-none" style={{ color: n.text }}>
                        {rank}
                    </span>
                    <span className="aspect-square h-[58%] rounded-full" style={{ background: ink(18) }} />
                    <span className="h-[22%] rounded-full" style={{ width: `${Number(width) * 0.5}%`, background: ink(26) }} />
                    <span className="ml-auto text-[10px] tabular-nums leading-none" style={{ color: n.soft }}>
                        {score}
                    </span>
                </span>
            ))}
        </span>
    );
}
