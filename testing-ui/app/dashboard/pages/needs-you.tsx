"use client";

// Needs you: one page for every decision, test and task, from all the workspaces (TODO.md, section 30).
// On the left, the list in the owner's order: what stops an agent first, then the work to test, the tasks only the owner
// can do, and the decisions whose default stands, folded in one group. Under them, what was cleared today and by whom.
// On the right, the item in front with all it takes to act on it, in the affectUI block made for its kind:
//   a command to allow       Permission Request: once, for one hour or always
//   a question or a choice   Decision Card: the options with the proposal marked, pictures for versions, your own words
//   work to test             Approval Card: the link to the exact page, the steps, what to expect, Works or Does not work
//   a task for the owner     Approval Card: the steps with their commands to copy, and Done, which the engine checks
// The agents that ask or failed come live from state.ts: an answer here lowers the count of the page list too.

import { CheckmarkCircle02Icon } from "@hugeicons/core-free-icons";
import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ArrowUpRight, Check, ChevronRight, Hand, MousePointerClick, SquareTerminal } from "lucide-react";
import { useEffect, useRef, useState, type ReactNode } from "react";
import { ApprovalCard } from "@/components/ui/approval-card-clean";
import { Button } from "@/components/ui/button-clean";
import { CodeBlock } from "@/components/ui/code-block-clean";
import { DecisionCard, type DecisionAnswer } from "@/components/ui/decision-card-clean";
import { EmptyState } from "@/components/ui/empty-state-clean";
import { PermissionRequest, type PermissionScope } from "@/components/ui/permission-request-clean";
import { SegmentedControl } from "@/components/ui/segmented-control-clean";
import { Spinner } from "@/components/ui/spinner-clean";
import { TextArea } from "@/components/ui/text-area-clean";
import { say } from "../../data-area/kit";
import { ago, fmt, hosts, workspaceById, type DashAgent } from "../data";
import { setDashboardPage } from "../index";
import { AgentMark, ToolMark, column } from "../kit";
import { clockNow, selectAgent, useClock, useDashboard, type Dashboard } from "../state";
import { ProjectMark, ProjectPicker, projectOfWorkspace, useProjects, useScope } from "../../shared/project-tools";
import { clearedToday, defaults, failureOf, happens, projectOf, riviera, tasks, tests, tiedFight, type Cleared, type Decide, type Do, type Item, type Kind, type Link, type Option, type Picture, type Test } from "./needs-you.data";
import "./needs-you.css";
import { useLayout } from "../../notion-layout/store";
import { NotionNeedsYou } from "../../notion-layout/needs-you";

type Group = "stops" | "test" | "do" | "defaults";
const groups: { id: Group; name: string }[] = [
    { id: "stops", name: "Stops an agent" },
    { id: "test", name: "To test" },
    { id: "do", name: "To do" },
    { id: "defaults", name: "Defaults that stand" },
];

/** One line of the list: an agent that asks or failed (`live`), or an item of needs-you.data.ts. */
type Entry = { id: string; group: Group; kind: Kind; title: string; workspace: string | null; project: string; /** When it started to wait, on the world's clock. */ since: number; cost: string; live?: DashAgent; item?: Item };
/** Cleared today, with the time on the world's clock. */
type Done = Omit<Cleared, "at"> & { at: number };

const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const surface = { background: "color-mix(in srgb, var(--at-raised) 16%, var(--at-sheet))", boxShadow: "0 0 0 1px color-mix(in srgb, var(--at-text) 8%, transparent)", borderRadius: "var(--theme-panel-radius, 14px)" };
const focus = "outline-none focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--at-accent)]";
const numbers = ["No", "One", "Two", "Three", "Four", "Five", "Six", "Seven", "Eight", "Nine", "Ten", "Eleven", "Twelve"];
const word = (n: number) => numbers[n] ?? String(n);
/** Every item of the data file. The tied fight shows once its dev server may run, Riviera was cleared this afternoon. */
const everything: Item[] = [...tests, tiedFight, riviera, ...tasks, ...defaults];
const groupOf = (item: Item): Group => (item.kind === "test" ? "test" : item.kind === "do" ? "do" : "defaults");
const firstSentence = (text: string) => text.match(/^[^?.]*[?.]/)?.[0] ?? text;

/** The page in the layout in front: its Notion version, given the Classic one to show until it is built. */
export function Page() {
    return useLayout() === "notion" ? <NotionNeedsYou fallback={<ClassicPage />} /> : <ClassicPage />;
}

function ClassicPage() {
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
    /** What the arrow of the list and "the next one" walk through: the folded group is out of the way. */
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
        say(`Later: ${entry.title}${/[?.!]$/.test(entry.title) ? "" : "."} It comes back tomorrow at 9:00`);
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

    // Another item in front: the pane starts at its top, and keeps the keyboard when the item it held was answered.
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
        <div data-dashboard-page="needs-you" className="@container h-full overflow-y-auto @[820px]:overflow-hidden">
            <div className={`${column} grid gap-3 pb-3 pt-2 @[820px]:h-full @[820px]:grid-cols-[clamp(300px,36%,400px)_minmax(0,1fr)]`}>
                <section ref={list} data-demo="needs-you-list" aria-label="Everything that waits on you" className="flex min-h-0 flex-col overflow-hidden" style={surface}>
                    <header className="shrink-0 px-4 pb-3 pt-4">
                        <div className="flex items-start gap-2.5">
                            {chief ? (
                                <span className="mt-px shrink-0">
                                    <AgentMark agent={chief} size={24} />
                                </span>
                            ) : null}
                            <p className="min-w-0 text-[13px] leading-[1.45]" aria-live="polite">
                                <span className="block font-medium text-[var(--at-text)]">{stops.length ? `${word(stops.length)} ${stops.length === 1 ? "agent is" : "agents are"} stopped on you.` : all.length ? "No agent is stopped on you." : "Nothing waits on you."}</span>
                                <span className="block text-[12.5px] text-[var(--at-soft)]">{rest ? `${word(rest)} ${stops.length ? "more " : ""}${rest === 1 ? "thing" : "things"} can wait.` : all.length ? "Nothing else waits." : "Chief adds what comes up."}</span>
                            </p>
                        </div>
                        <div className="mt-3 flex flex-wrap items-center gap-2">
                            <SegmentedControl
                                aria-label="Kind of item"
                                size="sm"
                                variant="tray"
                                value={kind}
                                onChange={setKind}
                                options={[
                                    { value: "all", label: "All" },
                                    { value: "decide", label: "Decide", count: count("decide") },
                                    { value: "test", label: "Test", count: count("test") },
                                    { value: "do", label: "Do", count: count("do") },
                                ]}
                            />
                            <span className="ml-auto">
                                <ProjectPicker />
                            </span>
                        </div>
                    </header>
                    <div
                        className="min-h-0 flex-1 overflow-y-auto px-1.5 pb-3"
                        onKeyDown={(event) => {
                            // The arrows walk the list, and the item under the focus comes in front.
                            if (event.key !== "ArrowDown" && event.key !== "ArrowUp") return;
                            const rows = [...event.currentTarget.querySelectorAll<HTMLElement>("[data-item]")];
                            const to = rows[rows.indexOf(document.activeElement as HTMLElement) + (event.key === "ArrowDown" ? 1 : -1)];
                            if (!to || !rows.includes(document.activeElement as HTMLElement)) return;
                            event.preventDefault();
                            to.focus();
                            to.click();
                        }}
                    >
                        {groups.map((group) => {
                            const entries = shown.filter((entry) => entry.group === group.id);
                            if (!entries.length) return null;
                            const folds = group.id === "defaults";
                            const open = !folds || unfolded;
                            return (
                                <div key={group.id} className="mt-1.5">
                                    <div className="flex h-8 items-center gap-2 pl-2.5 pr-1.5 text-[12px] text-[var(--at-soft)]">
                                        {folds ? (
                                            <button type="button" aria-expanded={open} onClick={() => setUnfolded(!unfolded)} className={`-ml-1.5 flex h-6 items-center gap-1 rounded-[6px] pl-1 pr-1.5 hover:bg-[var(--at-tint)] hover:text-[var(--at-text)] ${focus}`}>
                                                <ChevronRight size={13} strokeWidth={1.8} aria-hidden className="transition-transform duration-150" style={{ transform: open ? "rotate(90deg)" : undefined }} />
                                                {group.name}
                                                <span className="tabular-nums opacity-70">{entries.length}</span>
                                            </button>
                                        ) : (
                                            <h3 className="flex items-center gap-1.5 font-normal">
                                                {group.name}
                                                <span className="tabular-nums opacity-70">{entries.length}</span>
                                            </h3>
                                        )}
                                        {folds ? (
                                            <button type="button" onClick={takeDefaults} className={`ml-auto h-6 rounded-[6px] px-1.5 text-[var(--at-text)] hover:bg-[var(--at-tint)] ${focus}`}>
                                                Take every default
                                            </button>
                                        ) : null}
                                    </div>
                                    {open ? (
                                        <ul>
                                            <AnimatePresence initial={false}>
                                                {entries.map((entry) => (
                                                    <motion.li key={entry.id} layout={reduced ? false : "position"} initial={reduced ? false : { opacity: 0, height: 0 }} animate={{ opacity: 1, height: "auto" }} exit={reduced ? { opacity: 0 } : { opacity: 0, height: 0 }} transition={{ duration: 0.18, ease }} className="overflow-hidden">
                                                        <Row entry={entry} agent={markOf(entry)} on={current?.id === entry.id} later={later.includes(entry.id)} now={now} onPick={() => pick(entry.id)} />
                                                    </motion.li>
                                                ))}
                                            </AnimatePresence>
                                        </ul>
                                    ) : null}
                                </div>
                            );
                        })}
                        {cleared.length ? (
                            <div className="mt-3">
                                <h3 className="flex h-8 items-center gap-1.5 pl-2.5 text-[12px] font-normal text-[var(--at-soft)]">
                                    Done today
                                    <span className="tabular-nums opacity-70">{cleared.length}</span>
                                </h3>
                                <ul data-demo="needs-you-done">
                                    {cleared.map((item) => (
                                        <li key={item.id} className="group flex min-h-9 items-center gap-2.5 rounded-[8px] py-1.5 pl-2.5 pr-1.5 hover:bg-[var(--at-tint)]">
                                            <Check size={14} strokeWidth={1.8} aria-hidden className="shrink-0 text-[var(--at-green)]" />
                                            <span className="min-w-0 flex-1">
                                                <span className="block truncate text-[12.5px] text-[var(--at-soft)]" title={item.title}>
                                                    {item.title}
                                                </span>
                                                <span className="block truncate text-[12px] text-[var(--at-soft)] opacity-80">{doneWords(item)}</span>
                                            </span>
                                            {item.item ? (
                                                <button type="button" onClick={() => reopen(item)} className={`h-6 shrink-0 rounded-[6px] px-1.5 text-[12px] text-[var(--at-text)] opacity-0 hover:bg-[var(--at-press)] focus-visible:opacity-100 group-hover:opacity-100 ${focus}`}>
                                                    Reopen
                                                </button>
                                            ) : null}
                                        </li>
                                    ))}
                                </ul>
                            </div>
                        ) : null}
                    </div>
                </section>

                <section ref={pane} tabIndex={-1} data-demo="needs-you-item" aria-label={current ? current.title : "Nothing waits on you"} className="min-h-0 scroll-mt-2 overflow-y-auto outline-none" style={surface}>
                    <AnimatePresence mode="wait" initial={false}>
                        {current ? (
                            <motion.div key={current.id} initial={reduced ? false : { opacity: 0, y: 6 }} animate={{ opacity: 1, y: 0 }} exit={{ opacity: 0 }} transition={{ duration: 0.14, ease }} className="mx-auto max-w-[640px] px-5 pb-8 pt-5">
                                <Front entry={current} agent={markOf(current)} dash={dash} now={now} onLater={() => setAside(current)} onClear={(how, by) => clear(current, how, by)} onFreed={(agent, how) => setCleared((before) => [{ id: agent.id, title: failureOf(agent).title, by: "engine", how, at: clockNow() }, ...before])} />
                            </motion.div>
                        ) : (
                            <motion.div key="empty" initial={{ opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.14, ease }} className="flex h-full min-h-[320px] items-center justify-center">
                                <EmptyState bare icon={CheckmarkCircle02Icon} title={kind === "all" ? "Nothing waits on you" : "Nothing of this kind waits"} text={dash.running.length ? `${word(dash.running.length)} ${dash.running.length === 1 ? "agent keeps" : "agents keep"} working. Chief adds here what they need from you.` : "Chief adds here what the agents need from you."} action={kind === "all" ? undefined : <Button variant="secondary" size="sm" onClick={() => setKind("all")}>Show everything</Button>} />
                            </motion.div>
                        )}
                    </AnimatePresence>
                </section>
            </div>
        </div>
    );
}

const proposalOf = (item: Item | undefined): Option | undefined => (item?.kind === "decide" ? item.options.find((option) => option.proposed) : undefined);
const doneWords = (item: Done) => (item.by === "you" ? `${item.how}, by you at ${fmt.clock(item.at)}` : item.by === "engine" ? `Closed by the engine at ${fmt.clock(item.at)}: ${item.how.toLowerCase()}` : `Merged by Chief at ${fmt.clock(item.at)}: ${item.how.toLowerCase()}`);

// The list --------------------------------------------------------------------------------------------------------------

function Row({ entry, agent, on, later, now, onPick }: { entry: Entry; agent: DashAgent | undefined; on: boolean; later: boolean; now: number; onPick: () => void }) {
    const workspace = workspaceById.get(entry.workspace ?? "");
    const project = projectOfWorkspace(useProjects(), entry.workspace);
    const stops = entry.group === "stops";
    return (
        <button type="button" data-item={entry.id} aria-current={on || undefined} onClick={onPick} className={`flex w-full items-start gap-2.5 rounded-[8px] px-2.5 py-2 text-left transition-colors duration-100 ${on ? "bg-[var(--at-press)]" : "hover:bg-[var(--at-tint)]"} ${focus}`}>
            {agent ? (
                <span className="mt-0.5 shrink-0">
                    <AgentMark agent={agent} />
                </span>
            ) : null}
            <span className="min-w-0 flex-1">
                <span className={`line-clamp-2 text-[13px] leading-[1.4] ${later ? "text-[var(--at-soft)]" : "text-[var(--at-text)]"}`}>{entry.title}</span>
                <span className="mt-0.5 flex min-w-0 items-center gap-1.5 text-[12px] text-[var(--at-soft)]">
                    {project ? <ProjectMark project={project} size={12} /> : null}
                    <span className="truncate">{[project?.name, workspace?.title ?? entry.project].filter(Boolean).join(", ")}</span>
                </span>
            </span>
            <span className="shrink-0 pt-0.5 text-[12px] tabular-nums" style={{ color: stops && !later ? "var(--at-amber)" : "var(--at-soft)" }}>
                {later ? "Later" : fmt.span(now - entry.since)}
            </span>
        </button>
    );
}

// The item in front ---------------------------------------------------------------------------------------------------

type FrontProps = { entry: Entry; agent: DashAgent | undefined; dash: Dashboard; now: number; onLater: () => void; onClear: (how: string, by?: Done["by"]) => void; onFreed: (agent: DashAgent, how: string) => void };

function Front({ entry, agent, dash, now, onLater, onClear, onFreed }: FrontProps) {
    const workspace = workspaceById.get(entry.workspace ?? "");
    const stops = entry.group === "stops";
    const waited = fmt.span(now - entry.since);
    // An agent that asks is named by its own card: the top line is then the wait alone.
    const named = entry.live?.status === "waiting";
    const wait = (
        <p className="flex min-w-0 flex-1 items-baseline gap-2 text-[12.5px] leading-[1.45] text-[var(--at-soft)]">
            <span aria-hidden className="relative top-[-1px] size-[6px] shrink-0 rounded-full" style={{ background: stops ? "var(--at-amber)" : "color-mix(in srgb, var(--at-soft) 60%, transparent)" }} />
            {stops ? (
                <span>
                    <span className="text-[var(--at-text)]">The agent is stopped on this</span>, for {waited}
                </span>
            ) : (
                <span>
                    Waiting for {waited}. {entry.cost}
                </span>
            )}
        </p>
    );
    const setAside = (
        <Button variant="ghost" size="sm" onClick={onLater}>
            Later
        </Button>
    );
    return (
        <>
            {named ? (
                <header className="mb-3 flex items-center gap-3">
                    {wait}
                    {setAside}
                </header>
            ) : (
                <>
                    <header className="flex items-start gap-3">
                        {agent ? (
                            <span className="mt-0.5 shrink-0">
                                <AgentMark agent={agent} size={32} />
                            </span>
                        ) : null}
                        <div className="min-w-0 flex-1">
                            {workspace ? (
                                <button type="button" onClick={() => dash.open(workspace.id)} title="Open the workspace" className={`group -ml-1 flex max-w-full items-center gap-1 rounded-[6px] px-1 text-left text-[14px] font-medium text-[var(--at-text)] ${focus}`}>
                                    <span className="truncate decoration-[color-mix(in_srgb,var(--at-text)_40%,transparent)] underline-offset-[3px] group-hover:underline">{workspace.title}</span>
                                    <ArrowUpRight size={13} strokeWidth={1.8} aria-hidden className="shrink-0 text-[var(--at-soft)] opacity-0 transition-opacity duration-100 group-hover:opacity-100 group-focus-visible:opacity-100" />
                                </button>
                            ) : (
                                <p className="text-[14px] font-medium text-[var(--at-text)]">Chief</p>
                            )}
                            <p className="truncate text-[12.5px] text-[var(--at-soft)]">{workspace ? `${entry.project}, on ${hosts[workspace.host].name}` : `${entry.project}, from ${entry.item?.kind === "decide" ? "a list of decisions" : "the tasks only you can do"}`}</p>
                        </div>
                        {setAside}
                    </header>
                    <div className="mb-4 mt-3.5 flex">{wait}</div>
                </>
            )}
            {entry.live ? (
                entry.live.status === "waiting" ? (
                    <Ask agent={entry.live} dash={dash} onClear={onClear} />
                ) : (
                    <Choice key={entry.id} id={entry.id} from="The agent stopped" {...failureOf(entry.live)} onLater={onLater} onAnswer={(answer) => answerFailure(entry.live as DashAgent, answer, dash, onClear)} />
                )
            ) : entry.item?.kind === "decide" ? (
                <Choice key={entry.id} id={entry.id} from={entry.item.from} question={entry.item.question} options={entry.item.options} pick={entry.item.pick} links={entry.item.links} onLater={onLater} onAnswer={(answer) => answerDecision(entry.item as Decide, answer, workspace?.title, onClear)} />
            ) : entry.item?.kind === "test" ? (
                <Trial key={entry.id} item={entry.item} host={workspace ? hosts[workspace.host].name : hosts.home.name} chat={workspace?.title ?? "Chief"} onClear={onClear} />
            ) : entry.item?.kind === "do" ? (
                <Task key={entry.id} item={entry.item} dash={dash} onClear={onClear} onFreed={onFreed} />
            ) : null}
            {entry.live ? <Before agent={entry.live} /> : null}
        </>
    );
}

/** A command to allow: who asks, why, exactly what will happen, and for how long the yes holds. */
function Ask({ agent, dash, onClear }: { agent: DashAgent; dash: Dashboard; onClear: FrontProps["onClear"] }) {
    const ask = agent.ask;
    if (!ask) return null;
    const mac = hosts[ask.host].name;
    const command = ask.command ?? ask.title;
    const answer = (allow: boolean, scope: PermissionScope) => {
        if (!allow) {
            dash.deny(agent.id);
            return onClear("Denied");
        }
        dash.allow(agent.id);
        if (scope === "timed") say(`Allowed for 1 hour on ${mac}: ${command}`);
        if (scope === "always") say(`Always allowed on ${mac}: ${command}`);
        onClear(scope === "timed" ? "Allowed for 1 hour" : scope === "always" ? "Always allowed" : "Allowed once");
    };
    return (
        <div data-demo="needs-you-ask">
            <PermissionRequest
                className="!max-w-none"
                agent={{ name: agent.name, model: agent.model, avatar: <AgentMark agent={agent} /> }}
                action={ask.command ? "run a command" : ask.title.toLowerCase()}
                target={[projectOf[workspaceById.get(agent.id)?.repo ?? ""], mac].filter(Boolean).join(", on ")}
                toolIcon={<ToolMark tool="bash" size={13} />}
                risk="safe"
                reason={ask.question}
                preview={[...(ask.command ? [{ id: "command", label: ask.command, meta: "Terminal" }] : []), ...(happens[agent.id] ?? []).map((label, index) => ({ id: `then-${index}`, label }))]}
                previewLimit={4}
                onDecisionChange={(decision) => decision && answer(decision.allow, decision.scope)}
            />
        </div>
    );
}

function answerFailure(agent: DashAgent, answer: DecisionAnswer, dash: Dashboard, onClear: FrontProps["onClear"]) {
    if (answer === "approve" || answer === "decline") return;
    if ("option" in answer && answer.option === "aside") {
        dash.dismiss(agent.id);
        return onClear("Set aside");
    }
    dash.retry(agent.id);
    if ("text" in answer) say(`Sent to ${agent.name}, which tries again: ${answer.text}`);
    onClear("text" in answer ? `You said: ${answer.text}` : "It tries again");
}

function answerDecision(item: Decide, answer: DecisionAnswer, chat: string | undefined, onClear: FrontProps["onClear"]) {
    if (answer === "approve" || answer === "decline") return;
    const said = "text" in answer ? answer.text : (item.options.find((option) => option.id === answer.option)?.title ?? answer.option);
    say(chat ? `Sent to the chat ${chat}: ${said}` : `Chief wrote your answer into docs/TODO.md: ${said}`);
    onClear("text" in answer ? `You said: ${said}` : said);
}

/** A question with its options, the proposal marked, and room for the owner's own words. Versions show as pictures. */
function Choice({ id, from, question, options, pick, links, onLater, onAnswer }: { id: string; from: string; question: string; options: Option[]; pick?: boolean; links?: Link[]; onLater: () => void; onAnswer: (answer: DecisionAnswer) => void }) {
    return (
        <div data-demo="needs-you-choice" className="grid gap-3">
            {links?.length ? (
                <div className="flex flex-wrap items-center gap-2">
                    {links.map((link) => (
                        <Open key={link.address} link={link} host={hosts.home.name} bare />
                    ))}
                </div>
            ) : null}
            <DecisionCard
                decisions={[{ id, question, task: from, kind: pick ? "pick" : "decision", options: options.map((option) => ({ id: option.id, title: option.title, summary: option.summary, recommended: option.proposed, preview: option.picture ? <Drawing picture={option.picture} /> : undefined, blocks: ["title", "text", "text", "short", "progress"] })) }]}
                labels={{ recommended: "Proposed", own: "Or say it in your own words…" }}
                onDecide={(_, answer) => onAnswer(answer)}
                onLater={onLater}
            />
        </div>
    );
}

/** The apps the engine started in this session, by address: their link then opens at once. */
const started = new Set<string>();

/** A link to a page of the workspace's own running app. The engine starts the app first when it is not running. */
function Open({ link, host, bare }: { link: Link; host: string; /** Without the address after the button. */ bare?: boolean }) {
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
            <Button variant="secondary" size="sm" onClick={open} icon={state === "starting" ? <Spinner size={13} /> : undefined} iconRight={state === "starting" ? undefined : <ArrowUpRight size={13} strokeWidth={1.8} aria-hidden />}>
                {state === "starting" ? `Starting the app on ${host}` : `${state === "idle" ? "Start and open" : "Open"} ${link.label}`}
            </Button>
            {bare ? null : <span className="truncate font-[family-name:var(--code-font)] text-[11.5px] text-[var(--at-soft)]">{link.address.replace("http://", "")}</span>}
        </span>
    );
}

/** Work that is done and needs the owner's eyes: the page, the steps, what to expect, and Works or Does not work. */
function Trial({ item, host, chat, onClear }: { item: Test; host: string; chat: string; onClear: FrontProps["onClear"] }) {
    const [noting, setNoting] = useState(false);
    const [note, setNote] = useState("");
    const [tried, setTried] = useState<"idle" | "running" | "done">("idle");
    const send = () => {
        if (!note.trim()) return;
        say(`Sent to the chat ${chat}, which starts again: ${note.trim()}`);
        onClear(`Does not work: ${note.trim()}`);
    };
    const tryIt = () => {
        setTried("running");
        setTimeout(() => setTried("done"), 1400);
    };
    return (
        <div data-demo="needs-you-test">
            <ApprovalCard
                title={item.title}
                description={item.checks.join(", ")}
                icon={item.tryIt ? <SquareTerminal /> : <MousePointerClick />}
                status="pending"
                allowAlways={false}
                approveLabel="Works"
                denyLabel={noting ? "Send the note" : "Does not work"}
                onApprove={() => {
                    say(`Tested by you: ${item.title}`);
                    onClear("Works");
                }}
                onDeny={() => (noting ? send() : setNoting(true))}
            >
                <div className="grid gap-4 whitespace-normal text-[13px] leading-[1.5] text-[var(--at-text)]">
                    <p className="text-[var(--at-soft)]">{item.what}</p>
                    {item.links.length || item.tryIt ? (
                        <div className="flex flex-wrap items-center gap-x-4 gap-y-2">
                            {item.links.map((link) => (
                                <Open key={link.address} link={link} host={host} />
                            ))}
                            {item.tryIt ? (
                                <span className="flex min-w-0 items-center gap-2.5">
                                    <Button variant="secondary" size="sm" onClick={tryIt} loading={tried === "running"}>
                                        {tried === "done" ? "Try it again" : "Try it"}
                                    </Button>
                                    <span className="truncate font-[family-name:var(--code-font)] text-[11.5px] text-[var(--at-soft)]">{item.tryIt.command}</span>
                                </span>
                            ) : null}
                        </div>
                    ) : null}
                    {item.tryIt && tried === "done" ? <CodeBlock code={item.tryIt.output} filename={`Answered on ${host}`} copyable={false} /> : null}
                    <div className="grid gap-4 @[500px]:grid-cols-[minmax(0,1fr)_200px]">
                        <div>
                            <Label>How to test it</Label>
                            <Steps steps={item.steps.map((text) => ({ text }))} />
                            {item.account ? <p className="mt-3.5 text-[12.5px] text-[var(--at-soft)]">{item.account}</p> : null}
                        </div>
                        {item.picture ? (
                            <figure>
                                <Label>What to expect</Label>
                                <div className="mt-2 aspect-[16/10] overflow-hidden rounded-[8px]" style={{ boxShadow: "0 0 0 1px var(--at-line)" }}>
                                    <Drawing picture={item.picture} />
                                </div>
                                <figcaption className="mt-1.5 text-[12px] text-[var(--at-soft)]">The agent's own screenshot</figcaption>
                            </figure>
                        ) : null}
                    </div>
                    {noting ? (
                        <div
                            onKeyDown={(event) => {
                                // The card's own keys (Escape denies, Cmd-Enter approves) stay out of the note.
                                if (event.key === "Escape") {
                                    event.stopPropagation();
                                    setNoting(false);
                                } else if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
                                    event.stopPropagation();
                                    event.preventDefault();
                                    send();
                                }
                            }}
                        >
                            <TextArea autoFocus label="What is wrong?" hint={`Your note goes into the chat ${chat}, and that chat starts again at once.`} minRows={2} maxRows={6} value={note} placeholder="The second chart stays empty when…" onChange={(event) => setNote(event.target.value)} />
                        </div>
                    ) : null}
                </div>
            </ApprovalCard>
        </div>
    );
}

/** A step only the owner can do: the steps, a copy button on every command, and Done, which the engine checks by itself. */
function Task({ item, dash, onClear, onFreed }: { item: Do; dash: Dashboard; onClear: FrontProps["onClear"]; onFreed: FrontProps["onFreed"] }) {
    const [checking, setChecking] = useState(false);
    const done = () => {
        setChecking(true);
        return new Promise<void>((resolve) =>
            setTimeout(() => {
                resolve();
                const freed = dash.byId.get(item.frees ?? "");
                if (freed?.status === "failed") {
                    // Its cause is gone: the agent that was stopped on it goes on by itself.
                    dash.retry(freed.id);
                    onFreed(freed, "Its cause is gone, it tries again");
                    say(`Checked: ${item.check.ok}. ${freed.name} tries again`);
                } else say(`Checked: ${item.check.ok}`);
                onClear("Done");
            }, 1500),
        );
    };
    return (
        <div data-demo="needs-you-task" data-kind="do">
            <ApprovalCard title={item.title} description="Only you can do this" icon={<Hand />} status="pending" allowAlways={false} approveLabel={checking ? "Checking" : "Done"} onApprove={done}>
                <div className="grid gap-4 whitespace-normal text-[13px] leading-[1.5] text-[var(--at-text)]">
                    <p className="text-[var(--at-soft)]">{item.why}</p>
                    <Steps steps={item.steps} />
                    <p className="text-[12.5px] text-[var(--at-soft)]">{checking ? `${item.check.doing}…` : "Say Done and the engine looks by itself. It stays open, with the reason, if the check fails."}</p>
                </div>
            </ApprovalCard>
        </div>
    );
}

function Label({ children }: { children: ReactNode }) {
    return <p className="text-[12px] font-medium text-[var(--at-soft)]">{children}</p>;
}

function Steps({ steps }: { steps: { text: string; command?: string }[] }) {
    return (
        <ol className="mt-2 grid gap-2.5">
            {steps.map((step, index) => (
                <li key={step.text} className="grid grid-cols-[18px_minmax(0,1fr)] gap-x-2.5">
                    <span aria-hidden className="mt-[1.5px] flex size-[18px] items-center justify-center rounded-full text-[11px] tabular-nums text-[var(--at-soft)]" style={{ background: "color-mix(in srgb, var(--at-text) 8%, transparent)" }}>
                        {index + 1}
                    </span>
                    <div className="min-w-0">
                        <p>{step.text}</p>
                        {step.command ? <CodeBlock className="mt-2" code={step.command} language="bash" filename="Terminal" onCopy={() => say("Copied")} /> : null}
                    </div>
                </li>
            ))}
        </ol>
    );
}

/** What a step printed: the lines after its command, or all it says. */
const printed = (output = "") => (output.startsWith("$ ") ? output.split("\n").slice(1) : output.split("\n")).join(", ");

/** What the agent did just before it stopped: the proof at hand, and the way to its whole run. */
function Before({ agent }: { agent: DashAgent }) {
    const steps = agent.steps.filter((step) => step.state === "done" || step.state === "failed").slice(-3);
    if (!steps.length) return null;
    return (
        <div className="mt-6">
            <div className="flex items-center">
                <Label>{agent.status === "waiting" ? "Before it asked" : "Before it stopped"}</Label>
                <button
                    type="button"
                    onClick={() => {
                        selectAgent(agent.id);
                        setDashboardPage("agents");
                    }}
                    className={`ml-auto h-6 rounded-[6px] px-1.5 text-[12px] text-[var(--at-soft)] hover:bg-[var(--at-tint)] hover:text-[var(--at-text)] ${focus}`}
                >
                    See its whole run
                </button>
            </div>
            <ul className="mt-1.5 grid gap-px">
                {steps.map((step) => (
                    <li key={step.id} className="flex items-baseline gap-2.5 py-1 text-[12.5px]">
                        <span className="relative top-[2px] shrink-0 text-[var(--at-soft)]">
                            <ToolMark tool={step.tool} size={13} />
                        </span>
                        <span className="shrink-0 text-[var(--at-text)]">{step.label}</span>
                        <span className="min-w-0 flex-1 truncate text-right" style={{ color: step.state === "failed" ? "var(--at-red)" : "var(--at-soft)" }}>
                            {printed(step.output)}
                        </span>
                    </li>
                ))}
            </ul>
        </div>
    );
}

// What to expect: a drawing of the agent's screenshot --------------------------------------------------------------------

const tone = (percent: number) => `color-mix(in srgb, var(--at-text) ${percent}%, transparent)`;
const accent = (percent: number) => `color-mix(in srgb, var(--at-accent) ${percent}%, transparent)`;

/** The two designs wear their own colors, as their screenshots would. */
const designs: Record<"riviera" | "sorbet", { window: string; side: string; sheet: string; ink: string; accent: string }> = {
    riviera: { window: "#EFE9DD", side: "#E4DCCB", sheet: "#FBF8F2", ink: "#3A3833", accent: "#3D6FB4" },
    sorbet: { window: "#F6E4E2", side: "#F0D2D3", sheet: "#FFF8F5", ink: "#4A3A3D", accent: "#D9667F" },
};

function Drawing({ picture }: { picture: Picture }) {
    if (picture === "riviera" || picture === "sorbet") {
        const look = designs[picture];
        const ink = (percent: number) => `color-mix(in srgb, ${look.ink} ${percent}%, transparent)`;
        return (
            <div aria-hidden className="flex size-full gap-[3%] p-[4%]" style={{ background: look.window }}>
                <div className="flex w-[22%] flex-col gap-[7%] rounded-[3px] p-[5%]" style={{ background: look.side }}>
                    {[70, 90, 60, 80, 50].map((width, index) => (
                        <span key={width} className="h-[5%] rounded-full" style={{ width: `${width}%`, background: index === 1 ? look.accent : ink(26) }} />
                    ))}
                </div>
                <div className="flex flex-1 flex-col gap-[6%] rounded-[3px] px-[7%] py-[6%]" style={{ background: look.sheet }}>
                    <span className="h-[5%] w-[46%] self-end rounded-full" style={{ background: ink(30) }} />
                    <span className="h-[5%] w-[82%] rounded-full" style={{ background: ink(20) }} />
                    <span className="h-[5%] w-[64%] rounded-full" style={{ background: ink(20) }} />
                    <span className="flex h-[22%] w-[88%] items-end justify-end gap-[4%] rounded-[3px] p-[4%]" style={{ boxShadow: `inset 0 0 0 1px ${ink(16)}` }}>
                        <span className="h-[38%] w-[16%] rounded-[2px]" style={{ background: ink(16) }} />
                        <span className="h-[38%] w-[16%] rounded-[2px]" style={{ background: look.accent }} />
                    </span>
                    <span className="mt-auto h-[16%] w-full rounded-[3px]" style={{ boxShadow: `inset 0 0 0 1px ${ink(18)}` }} />
                </div>
                <div className="flex w-[24%] flex-col gap-[7%] rounded-[3px] p-[5%]" style={{ background: look.sheet }}>
                    {[80, 55, 70].map((width) => (
                        <span key={width} className="h-[5%] rounded-full" style={{ width: `${width}%`, background: ink(22) }} />
                    ))}
                </div>
            </div>
        );
    }
    if (picture === "charts")
        return (
            <div aria-hidden className="flex size-full flex-col gap-[7%] p-[7%]" style={{ background: tone(4) }}>
                <span className="h-[7%] w-[34%] rounded-full" style={{ background: tone(30) }} />
                <div className="grid flex-1 grid-cols-3 gap-[5%]">
                    {[[40, 55, 48, 70, 62, 86], [30, 42, 38, 52, 64, 60], [62, 58, 70, 66, 78, 92]].map((bars, chart) => (
                        <div key={bars.join()} className="flex flex-col gap-[8%] rounded-[4px] p-[10%]" style={{ background: tone(5), boxShadow: `inset 0 0 0 1px ${tone(8)}` }}>
                            <span className="h-[9%] w-[60%] rounded-full" style={{ background: tone(22) }} />
                            <div className="flex flex-1 items-end gap-[8%]">
                                {bars.map((height, index) => (
                                    <span key={`${height}-${index}`} className="flex-1 rounded-[1.5px]" style={{ height: `${height}%`, background: accent(index === bars.length - 1 ? 95 : chart === 1 ? 38 : 55) }} />
                                ))}
                            </div>
                        </div>
                    ))}
                </div>
            </div>
        );
    if (picture === "sizes")
        return (
            <div aria-hidden className="flex size-full items-end justify-center gap-[7%] p-[9%]" style={{ background: tone(4) }}>
                {[
                    [22, "160"],
                    [34, "640"],
                    [52, "1,280"],
                ].map(([size, label]) => (
                    <div key={label} className="flex flex-col items-center gap-[6px]" style={{ width: `${size}%` }}>
                        <div className="relative aspect-square w-full overflow-hidden rounded-[4px]" style={{ background: accent(26), boxShadow: `inset 0 0 0 1px ${tone(10)}` }}>
                            <span className="absolute right-[18%] top-[16%] size-[16%] rounded-full" style={{ background: accent(90) }} />
                            <span className="absolute -bottom-[30%] -left-[12%] size-[72%] rotate-45 rounded-[12%]" style={{ background: accent(62) }} />
                            <span className="absolute -bottom-[38%] right-[-8%] size-[64%] rotate-45 rounded-[12%]" style={{ background: accent(44) }} />
                        </div>
                        <span className="text-[9.5px] tabular-nums leading-none text-[var(--at-soft)]">{label}</span>
                    </div>
                ))}
            </div>
        );
    return (
        <div aria-hidden className="flex size-full flex-col justify-center gap-[6%] px-[9%] py-[8%]" style={{ background: tone(4) }}>
            {[
                [1, 78, "2,410", true],
                [1, 64, "2,410", true],
                [3, 70, "2,180", false],
                [4, 52, "1,960", false],
            ].map(([rank, width, score, tied], index) => (
                <div key={index} className="flex h-[17%] items-center gap-[5%] rounded-[4px] px-[5%]" style={{ background: tied ? accent(16) : tone(5) }}>
                    <span className="w-[7%] text-[10.5px] font-medium tabular-nums leading-none text-[var(--at-text)]">{rank}</span>
                    <span className="aspect-square h-[58%] rounded-full" style={{ background: tone(18) }} />
                    <span className="h-[22%] rounded-full" style={{ width: `${Number(width) * 0.5}%`, background: tone(26) }} />
                    <span className="ml-auto text-[9.5px] tabular-nums leading-none text-[var(--at-soft)]">{score}</span>
                </div>
            ))}
        </div>
    );
}
