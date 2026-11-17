"use client";

// A, "Health report": a calm column to read top to bottom. The summary says in words what the checks found; each check
// follows with its sentence first and its evidence under it. The contents at the side say where each finding is.

import { useEffect, useRef, useState } from "react";
import { Button, ProductionFrame, Segmented, g } from "../../kit";
import { BrokenView, DuplicatePair, DuplicatesActions, DuplicatesList, DuplicatesVerdict, QualityView, QueriesView, ReadOnlyNote } from "./checks";
import { GraphCanvas, HopList, WalkTrail } from "./graph";
import { brokenCount, collection, duplicatePairs, efRuns } from "./logic";
import { CollectionView, ConnectionLine, Dot, PointDetail, PointsBar, PointsTable, checkSummaries, checkedAt, tone, useChecks, type Area, type CheckId } from "./parts";
import { PgvectorView } from "./pgvector";

type Tab = "report" | "points" | "explore" | "pgvector";
const tabOf = (area: Area): Tab => (area === "points" ? "points" : area === "explore" ? "explore" : area === "pgvector" ? "pgvector" : "report");
const sections: { id: "summary" | CheckId; title: string }[] = [
    { id: "summary", title: "Summary" },
    { id: "duplicates", title: "Near duplicates" },
    { id: "broken", title: "Empty and broken" },
    { id: "quality", title: "Search quality" },
    { id: "queries", title: "The app's questions" },
];

export function VariantA({ state }: { state: string | null }) {
    const checks = useChecks(state, "overview");
    const tab = tabOf(checks.area);
    return (
        <ProductionFrame on={tab === "pgvector"} className="@container">
            <div className="flex h-full min-h-0 flex-col">
                <header className="flex h-[60px] shrink-0 items-center gap-5 px-6">
                    {tab === "pgvector" ? (
                        <h1 className="text-[13px]" style={{ color: g.soft }}>
                            The Vectors tab of a Postgres column
                        </h1>
                    ) : (
                        <>
                            <h1 className="shrink-0 text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                {collection.name}
                            </h1>
                            <ConnectionLine className="hidden @[860px]:flex" />
                        </>
                    )}
                    <div className="ml-auto">
                        <Segmented<Tab>
                            label="View"
                            value={tab}
                            onChange={(next) => checks.go(next === "report" ? "overview" : next)}
                            options={[
                                { id: "report", label: "Report" },
                                { id: "points", label: "Points" },
                                { id: "explore", label: "Explore" },
                                { id: "pgvector", label: "pgvector" },
                            ]}
                        />
                    </div>
                </header>
                <div className="min-h-0 flex-1">
                    {tab === "report" ? <Report checks={checks} jump={checks.area} /> : null}
                    {tab === "points" ? <PointsTab checks={checks} /> : null}
                    {tab === "explore" ? <ExploreTab checks={checks} /> : null}
                    {tab === "pgvector" ? (
                        <div className="h-full overflow-y-auto">
                            <div className="mx-auto max-w-[960px] px-8 pb-20 pt-6">
                                <PgvectorView />
                            </div>
                        </div>
                    ) : null}
                </div>
            </div>
        </ProductionFrame>
    );
}

function Report({ checks, jump }: { checks: ReturnType<typeof useChecks>; jump: Area }) {
    const scroller = useRef<HTMLDivElement>(null);
    const [active, setActive] = useState<string>("summary");
    const [allPairs, setAllPairs] = useState(false);
    const summaries = checkSummaries(checks.ef);
    const byId = (id: CheckId) => summaries.find((item) => item.id === id);

    useEffect(() => {
        const target = jump === "collection" ? "summary" : jump;
        const element = scroller.current?.querySelector<HTMLElement>(`[data-section="${target}"]`);
        if (element && scroller.current && target !== "overview") scroller.current.scrollTop = element.offsetTop - 24;
    }, [jump]);

    useEffect(() => {
        const root = scroller.current;
        if (!root) return;
        const update = () => {
            const marks = [...root.querySelectorAll<HTMLElement>("[data-section]")];
            const line = root.scrollTop + 120;
            const current = marks.filter((mark) => mark.offsetTop <= line).pop() ?? marks[0];
            const atEnd = root.scrollTop + root.clientHeight >= root.scrollHeight - 4;
            setActive(atEnd ? marks[marks.length - 1]?.dataset.section ?? "summary" : current?.dataset.section ?? "summary");
        };
        update();
        root.addEventListener("scroll", update, { passive: true });
        return () => root.removeEventListener("scroll", update);
    }, []);

    const go = (id: string) => {
        const element = scroller.current?.querySelector<HTMLElement>(`[data-section="${id}"]`);
        if (element && scroller.current) scroller.current.scrollTo({ top: element.offsetTop - 24, behavior: window.matchMedia("(prefers-reduced-motion: reduce)").matches ? "auto" : "smooth" });
    };
    const pairs = duplicatePairs();
    const look = summaries.filter((item) => item.tone === "look").length;

    return (
        <div className="flex h-full min-h-0">
            <nav aria-label="Contents" className="hidden w-[248px] shrink-0 px-5 pt-7 @[1120px]:block">
                <ul className="space-y-0.5">
                    {sections.map((section) => {
                        const summary = section.id === "summary" ? null : byId(section.id);
                        const on = active === section.id;
                        return (
                            <li key={section.id}>
                                <button type="button" onClick={() => go(section.id)} aria-current={on || undefined} className="flex h-8 w-full items-center gap-2.5 rounded-lg px-2.5 text-left text-[13px] transition-colors duration-150 hover:bg-[var(--tint)]" style={{ background: on ? g.press : undefined, color: on ? g.text : g.soft }}>
                                    <span className="flex w-2 justify-center">{summary ? <Dot color={tone[summary.tone]} size={6} /> : null}</span>
                                    <span className="min-w-0 flex-1 truncate">{section.title}</span>
                                    {summary ? (
                                        <span className="shrink-0 text-[12px] tabular-nums" style={{ color: g.mute }}>
                                            {summary.count}
                                        </span>
                                    ) : null}
                                </button>
                            </li>
                        );
                    })}
                </ul>
                <p className="mt-5 px-2.5 text-[12px] leading-[1.5]" style={{ color: g.mute }}>
                    Checked {checkedAt.toLowerCase()}. The checks run again when the collection changes.
                </p>
            </nav>
            <div ref={scroller} className="relative min-h-0 flex-1 overflow-y-auto">
                <article className="mx-auto max-w-[820px] px-8 pb-28 pt-7">
                    <section data-section="summary">
                        <p className="max-w-[64ch] text-[16px] leading-[1.65]" style={{ color: g.text }}>
                            {collection.points.toLocaleString("en-US")} notes from Strava activities, ready to search.{" "}
                            <span style={{ color: g.soft }}>
                                {look === 3 ? "Three" : look} checks found something to look at: {pairs.length} near duplicates, {brokenCount()} empty or broken points, and 3 of the app&apos;s questions that land where no note is. The search itself is good: it finds {efRuns[checks.ef].found} of the exact top 10.
                            </span>
                        </p>
                        <div className="mt-9">
                            <CollectionView />
                        </div>
                    </section>

                    <section data-section="duplicates" className="mt-20">
                        <DuplicatesVerdict />
                        <div className="mt-4 flex items-center gap-1.5">
                            <DuplicatesActions />
                        </div>
                        <div className="mt-5">
                            {allPairs ? (
                                <DuplicatesList checks={checks} />
                            ) : (
                                <div className="space-y-1.5">
                                    {pairs.slice(0, 4).map((pair, index) => (
                                        <DuplicatePair key={pair.copy.id} pair={pair} selected={checks.pair === index} onSelect={() => checks.setPair(index)} />
                                    ))}
                                </div>
                            )}
                        </div>
                        <div className="mt-3 flex items-center gap-4">
                            <Button size="sm" tone="quiet" onClick={() => setAllPairs((value) => !value)}>
                                {allPairs ? "Show the first 4 pairs" : `Show all ${pairs.length} pairs`}
                            </Button>
                            <ReadOnlyNote />
                        </div>
                    </section>

                    <section data-section="broken" className="mt-20">
                        <BrokenView />
                    </section>

                    <section data-section="quality" className="mt-20">
                        <QualityView checks={checks} />
                    </section>

                    <section data-section="queries" className="mt-20">
                        <QueriesView checks={checks} mapClass="h-[300px]" />
                    </section>
                </article>
            </div>
        </div>
    );
}

function PointsTab({ checks }: { checks: ReturnType<typeof useChecks> }) {
    return (
        <div className="flex h-full min-h-0">
            <div className="flex min-w-0 flex-1 flex-col">
                <div className="shrink-0 px-6 pb-3">
                    <PointsBar checks={checks} />
                </div>
                <PointsTable checks={checks} className="min-h-0 flex-1" />
            </div>
            {checks.pointId !== null ? (
                <aside aria-label="The chosen point" className="w-[400px] shrink-0 overflow-y-auto px-6 pb-8 pt-1">
                    <PointDetail id={checks.pointId} checks={checks} onClose={() => checks.openPoint(null)} />
                </aside>
            ) : null}
        </div>
    );
}

function ExploreTab({ checks }: { checks: ReturnType<typeof useChecks> }) {
    return (
        <div className="flex h-full min-h-0 flex-col">
            <div className="shrink-0 px-6 pb-2">
                <WalkTrail checks={checks} />
            </div>
            <div className="flex min-h-0 flex-1">
                <GraphCanvas checks={checks} className="min-w-0 flex-1" />
                <aside aria-label="The current hop" className="flex w-[360px] shrink-0 flex-col px-6 pb-5 pt-2">
                    <HopList checks={checks} />
                </aside>
            </div>
        </div>
    );
}
