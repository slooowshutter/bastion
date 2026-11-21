"use client";

// E, "Checks run": the checks read like the workspace's own Checks. One row each, with its state, what it found and how
// long it took; "Run all again" runs them one after the other. A row opens its evidence in a sheet that rises over the page.

import { AnimatePresence, motion, useReducedMotion } from "framer-motion";
import { ChevronDown, ChevronRight, Database, Play, X } from "lucide-react";
import { useEffect, useState } from "react";
import { Button, IconButton, MenuButton, MenuItem, MenuLabel, ProductionFrame, TagMark, Working, ease, floatShadow, g, mono, stroke } from "../../kit";
import { BrokenView, DuplicatesActions, DuplicatesList, DuplicatesVerdict, QualityView, QueriesView, ReadOnlyNote } from "./checks";
import { GraphCanvas, HopList, WalkTrail } from "./graph";
import { collection, pgProd, pgv, qdrant } from "./logic";
import { CollectionView, ConnectionLine, PointDetail, PointsBar, PointsTable, StatusGlyph, checkSummaries, checkedAt, useChecks, type Area, type CheckId, type Checks } from "./parts";
import { PgvectorView } from "./pgvector";

type View = "checks" | "points" | "explore";
type SheetId = CheckId | "collection" | "pgvector" | "point";
const viewOf = (area: Area): View => (area === "points" ? "points" : area === "explore" ? "explore" : "checks");
const sheetOf = (area: Area): SheetId | null => (area === "duplicates" || area === "broken" || area === "quality" || area === "queries" || area === "collection" || area === "pgvector" ? area : null);
const viewName: Record<View, string> = { checks: "Checks", points: "Points", explore: "Explore" };

function Crumbs({ checks }: { checks: Checks }) {
    const view = viewOf(checks.area);
    const go = (area: Area) => checks.go(area);
    return (
        <nav aria-label="Where you are" className="flex min-w-0 items-center gap-1 text-[13px]">
            <span className="flex shrink-0 items-center gap-2 px-1.5" style={{ color: g.soft }}>
                {qdrant.name}
                <TagMark tag={qdrant.tag} size="sm" />
            </span>
            <ChevronRight size={14} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
            <MenuButton
                label="Choose the vectors to check"
                className="h-7 px-2"
                width={300}
                menu={(close) => (
                    <>
                        <MenuLabel>{qdrant.name}</MenuLabel>
                        <MenuItem selected onClick={close} hint="48,000 points">
                            <span className={mono}>{collection.name}</span>
                        </MenuItem>
                        <MenuLabel>{pgProd.name}, Production</MenuLabel>
                        <MenuItem
                            onClick={() => {
                                go("pgvector");
                                close();
                            }}
                            hint="pgvector"
                        >
                            <span className={mono}>strava_activities.embedding</span>
                        </MenuItem>
                    </>
                )}
            >
                <span className={mono} style={{ color: g.text }}>
                    {collection.name}
                </span>
                <ChevronDown size={13} strokeWidth={1.75} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
            <ChevronRight size={14} strokeWidth={stroke} style={{ color: g.faint }} aria-hidden />
            <MenuButton
                label="Choose the view"
                className="h-7 px-2"
                width={200}
                menu={(close) =>
                    (["checks", "points", "explore"] as View[]).map((item) => (
                        <MenuItem
                            key={item}
                            selected={view === item}
                            onClick={() => {
                                go(item === "checks" ? "overview" : item);
                                close();
                            }}
                        >
                            {viewName[item]}
                        </MenuItem>
                    ))
                }
            >
                <span className="font-medium" style={{ color: g.text }}>
                    {viewName[view]}
                </span>
                <ChevronDown size={13} strokeWidth={1.75} style={{ color: g.mute }} aria-hidden />
            </MenuButton>
        </nav>
    );
}

/** A sheet that rises over the page from the bottom, for the evidence of one check. Escape closes it. */
function RiseSheet({ title, aside, onClose, children }: { title: React.ReactNode; aside?: React.ReactNode; onClose: () => void; children: React.ReactNode }) {
    const reduced = useReducedMotion();
    useEffect(() => {
        const onKey = (event: KeyboardEvent) => event.key === "Escape" && onClose();
        window.addEventListener("keydown", onKey);
        return () => window.removeEventListener("keydown", onKey);
    }, [onClose]);
    return (
        <>
            <motion.button type="button" aria-label="Close the sheet" onClick={onClose} className="absolute inset-0 z-30 cursor-default" style={{ background: "rgba(12,12,11,0.5)" }} initial={reduced ? false : { opacity: 0 }} animate={{ opacity: 1 }} exit={{ opacity: 0 }} transition={{ duration: 0.16, ease }} />
            <motion.section
                role="dialog"
                aria-label={typeof title === "string" ? title : "Details"}
                className="absolute inset-x-3 bottom-0 top-14 z-40 flex flex-col overflow-hidden rounded-t-[16px]"
                style={{ background: "#232322", boxShadow: floatShadow }}
                initial={reduced ? false : { y: 28, opacity: 0 }}
                animate={{ y: 0, opacity: 1 }}
                exit={{ y: 28, opacity: 0 }}
                transition={{ duration: 0.18, ease }}
            >
                <header className="flex h-[52px] shrink-0 items-center gap-3 pl-6 pr-3">
                    <span aria-hidden className="absolute left-1/2 top-1.5 h-1 w-9 -translate-x-1/2 rounded-full" style={{ background: "rgba(255,255,255,0.12)" }} />
                    <h2 className="min-w-0 flex-1 truncate text-[14px] font-semibold" style={{ color: g.text }}>
                        {title}
                    </h2>
                    {aside}
                    <IconButton label="Close" icon={X} onClick={onClose} />
                </header>
                <div className="min-h-0 flex-1 overflow-y-auto overscroll-contain">
                    <div className="mx-auto max-w-[1040px] px-6 pb-16 pt-2">{children}</div>
                </div>
            </motion.section>
        </>
    );
}

function Facts() {
    const items: [string, React.ReactNode][] = [
        [
            "State",
            <span key="s" className="inline-flex items-center gap-2">
                <span className="size-[7px] rounded-full" style={{ background: g.green }} />
                Green
            </span>,
        ],
        ["Points", collection.points.toLocaleString("en-US")],
        ["Vectors", "note 1,536 and title 384"],
        ["Distance", "Cosine"],
        ["Payload indexes", String(collection.payloadIndexes.length)],
        ["Shards", String(collection.shards)],
    ];
    return (
        <span className="flex flex-wrap gap-x-9 gap-y-3">
            {items.map(([label, value]) => (
                <span key={label} className="block">
                    <span className="block text-[12px]" style={{ color: g.mute }}>
                        {label}
                    </span>
                    <span className="mt-0.5 block text-[13.5px] tabular-nums" style={{ color: g.text }}>
                        {value}
                    </span>
                </span>
            ))}
        </span>
    );
}

export function VariantE({ state }: { state: string | null }) {
    const checks = useChecks(state, "overview");
    const view = viewOf(checks.area);
    const [sheet, setSheet] = useState<SheetId | null>(() => sheetOf(checks.area) ?? (state === "point" ? "point" : null));
    const [running, setRunning] = useState<number | null>(null);
    const [ranNow, setRanNow] = useState(false);
    const summaries = checkSummaries(checks.ef);
    const { run, ef } = checks;

    useEffect(() => {
        if (running === null) return;
        if (running === 2) run(ef);
        const id = setTimeout(() => {
            if (running >= summaries.length - 1) {
                setRunning(null);
                setRanNow(true);
            } else setRunning(running + 1);
        }, running === 2 ? 1500 : 700);
        return () => clearTimeout(id);
        // eslint-disable-next-line react-hooks/exhaustive-deps
    }, [running]);

    const open = (id: SheetId) => setSheet(id);
    const close = () => {
        setSheet(null);
        if (checks.area !== "points" && checks.area !== "explore") checks.go("overview");
    };
    const look = summaries.filter((item) => item.tone === "look").length;

    return (
        <ProductionFrame on={sheet === "pgvector"} className="@container">
            <div className="relative flex h-full min-h-0 flex-col overflow-hidden">
                <header className="flex h-[54px] shrink-0 items-center gap-4 pl-4 pr-5">
                    <Crumbs checks={checks} />
                </header>

                {view === "checks" ? (
                    <div className="min-h-0 flex-1 overflow-y-auto">
                        <div className="mx-auto max-w-[920px] px-8 pb-20 pt-6">
                            <button type="button" onClick={() => open("collection")} title="The collection in full" className="group -mx-4 flex w-[calc(100%+32px)] items-center gap-4 rounded-[12px] px-4 py-3.5 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <span className="min-w-0 flex-1">
                                    <Facts />
                                </span>
                                <ChevronRight size={15} strokeWidth={stroke} className="shrink-0 opacity-50 transition-opacity duration-150 group-hover:opacity-100" style={{ color: g.soft }} aria-hidden />
                            </button>

                            <div className="mt-10 flex items-end gap-4">
                                <div className="min-w-0 flex-1">
                                    <h2 className="text-[15px] font-semibold tracking-[-0.01em]" style={{ color: g.text }}>
                                        {summaries.length} checks, {look} to look at
                                    </h2>
                                    <p className="mt-1 text-[12.5px]" style={{ color: g.mute }}>
                                        {running !== null ? `Running ${summaries[running].title.toLowerCase()}…` : `${ranNow ? "Checked just now" : `Checked ${checkedAt.toLowerCase()}`}. They run again when the collection changes.`}
                                    </p>
                                </div>
                                <Button size="sm" icon={Play} onClick={() => setRunning(0)} disabled={running !== null}>
                                    Run all again
                                </Button>
                            </div>

                            <ul className="mt-4">
                                {summaries.map((summary, index) => {
                                    const busy = running === index;
                                    const waiting = running !== null && index > running;
                                    return (
                                        <li key={summary.id}>
                                            <button type="button" onClick={() => open(summary.id)} className="group -mx-3 grid w-[calc(100%+24px)] grid-cols-[20px_minmax(0,220px)_minmax(0,1fr)_auto_16px] items-center gap-x-4 rounded-[10px] px-3 py-3.5 text-left transition-colors duration-150 hover:bg-[var(--tint)]" style={{ boxShadow: index ? `inset 0 1px 0 ${g.line}` : undefined }}>
                                                <span className="flex justify-center">{busy ? <Working label="Running" /> : <span style={{ opacity: waiting ? 0.4 : 1 }}><StatusGlyph value={summary.tone} /></span>}</span>
                                                <span className="truncate text-[13.5px] font-medium" style={{ color: waiting ? g.mute : g.text }}>
                                                    {summary.title}
                                                </span>
                                                <span className="truncate text-[13px]" style={{ color: g.soft }}>
                                                    {busy ? (summary.id === "quality" && checks.running ? `Comparing ${checks.running.done} of 100 samples…` : "Running…") : summary.line}
                                                </span>
                                                <span className="text-[12px] tabular-nums" style={{ color: g.mute }}>
                                                    {busy ? "" : waiting ? "Waiting" : summary.took}
                                                </span>
                                                <ChevronRight size={15} strokeWidth={stroke} className="opacity-50 transition-opacity duration-150 group-hover:opacity-100" style={{ color: g.soft }} aria-hidden />
                                            </button>
                                        </li>
                                    );
                                })}
                            </ul>

                            <h3 className="mt-12 text-[13.5px] font-semibold" style={{ color: g.text }}>
                                The same notes in Postgres
                            </h3>
                            <button type="button" onClick={() => open("pgvector")} className="group -mx-3 mt-2 grid w-[calc(100%+24px)] grid-cols-[20px_minmax(0,1fr)_auto_16px] items-center gap-x-4 rounded-[10px] px-3 py-3.5 text-left transition-colors duration-150 hover:bg-[var(--tint)]">
                                <Database size={15} strokeWidth={stroke} style={{ color: g.mute }} aria-hidden />
                                <span className="min-w-0">
                                    <span className="flex items-center gap-3">
                                        <span className={`${mono} truncate text-[13px]`} style={{ color: g.text }}>
                                            strava_activities.embedding
                                        </span>
                                        <TagMark tag="production" size="sm" />
                                    </span>
                                    <span className="mt-0.5 block truncate text-[12.5px]" style={{ color: g.soft }}>
                                        {pgv.withVector.toLocaleString("en-US")} of {pgv.rows.toLocaleString("en-US")} rows have a vector. The fast search finds {pgv.quality.found} of the exact top 10.
                                    </span>
                                </span>
                                <span className="text-[12px]" style={{ color: g.mute }}>
                                    {pgv.checkedAt}
                                </span>
                                <ChevronRight size={15} strokeWidth={stroke} className="opacity-50 transition-opacity duration-150 group-hover:opacity-100" style={{ color: g.soft }} aria-hidden />
                            </button>
                        </div>
                    </div>
                ) : null}

                {view === "points" ? (
                    <div className="flex min-h-0 flex-1 flex-col">
                        <div className="flex h-11 shrink-0 items-center px-5">
                            <PointsBar checks={checks} />
                        </div>
                        <PointsTable
                            checks={{
                                ...checks,
                                openPoint: (id) => {
                                    checks.openPoint(id);
                                    setSheet(id === null ? null : "point");
                                },
                            }}
                            className="min-h-0 flex-1"
                        />
                    </div>
                ) : null}

                {view === "explore" ? (
                    <div className="flex min-h-0 flex-1">
                        <div className="flex min-w-0 flex-1 flex-col">
                            <div className="shrink-0 px-5 pt-1">
                                <WalkTrail checks={checks} />
                            </div>
                            <GraphCanvas checks={checks} className="min-h-0 flex-1" />
                        </div>
                        <aside aria-label="The current hop" className="flex w-[360px] shrink-0 flex-col px-5 pb-5 pt-1">
                            <HopList checks={checks} />
                        </aside>
                    </div>
                ) : null}

                <AnimatePresence>
                    {sheet === "collection" ? (
                        <RiseSheet key="collection" title={collection.name} aside={<ConnectionLine />} onClose={close}>
                            <CollectionView />
                        </RiseSheet>
                    ) : null}
                    {sheet === "duplicates" ? (
                        <RiseSheet key="duplicates" title="Near duplicates" onClose={close} aside={<DuplicatesActions />}>
                            <DuplicatesVerdict />
                            <div className="mt-5">
                                <DuplicatesList checks={checks} />
                            </div>
                            <div className="mt-4">
                                <ReadOnlyNote />
                            </div>
                        </RiseSheet>
                    ) : null}
                    {sheet === "broken" ? (
                        <RiseSheet key="broken" title="Empty and broken points" onClose={close}>
                            <BrokenView columns />
                        </RiseSheet>
                    ) : null}
                    {sheet === "quality" ? (
                        <RiseSheet key="quality" title="Search quality" onClose={close}>
                            <QualityView checks={checks} />
                        </RiseSheet>
                    ) : null}
                    {sheet === "queries" ? (
                        <RiseSheet key="queries" title="The app's questions" onClose={close}>
                            <QueriesView checks={checks} mapClass="h-[380px]" />
                        </RiseSheet>
                    ) : null}
                    {sheet === "pgvector" ? (
                        <RiseSheet key="pgvector" title="pgvector on Production" onClose={close}>
                            <PgvectorView />
                        </RiseSheet>
                    ) : null}
                    {sheet === "point" && checks.pointId !== null ? (
                        <RiseSheet key="point" title={`Point ${checks.pointId}`} onClose={() => {
                            setSheet(null);
                            checks.openPoint(null);
                        }}>
                            <div className="mx-auto max-w-[640px]">
                                <PointDetail id={checks.pointId} checks={{ ...checks, explore: (id) => {
                                    setSheet(null);
                                    checks.explore(id);
                                } }} />
                            </div>
                        </RiseSheet>
                    ) : null}
                </AnimatePresence>
            </div>
        </ProductionFrame>
    );
}
