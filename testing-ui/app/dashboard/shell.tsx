"use client";

// The frame of the Dashboard: the page list with its live count, what works right now, and the page in front.
// `DashboardView` fills a tab of the dock; `DashboardStandalone` is the same thing alone in a window, at /dashboard.

import { motion, useReducedMotion } from "framer-motion";
import { useEffect, useRef, useState } from "react";
import { NumberTicker } from "@/components/ui/number-ticker";
import { RunningNow, type RunningTask } from "@/components/ui/running-now-clean";
import { Toast, dataVars, g } from "../data-area/kit";
import { IdeProvider } from "../shared/ide-state";
import { ThemeExplorer } from "../variants/theme-explorer";
import { LookRoot } from "../variants/v11-palette";
import { AuiTheme } from "./aui-theme";
import { dashboardPages, setDashboardPage, useDashboardPage, type DashboardPageId } from "./index";
import { pages } from "./pages/registry";
import { useUrgentCount } from "./pages/security";
import { selectAgent, useDashboard, type Dashboard } from "./state";

const ease: [number, number, number, number] = [0.2, 0, 0, 1];
const radius = "var(--theme-button-radius, 8px)";

/**
 * The pages as a quiet row of words, unlike the dock's tabs above it. A short line marks the page in front and glides to the next.
 * Needs you counts in amber what waits on you; Security counts in red the holes to fix now.
 */
function PageList({ page, waiting, urgent }: { page: DashboardPageId; waiting: number; urgent: number }) {
    const reduced = useReducedMotion();
    // A narrow tab cannot show every page: the row scrolls so the page in front is always in view.
    const row = useRef<HTMLElement>(null);
    useEffect(() => {
        row.current?.querySelector('[aria-current="page"]')?.scrollIntoView({ block: "nearest", inline: "nearest" });
    }, [page]);
    return (
        <nav ref={row} aria-label="Dashboard pages" className="-ml-2.5 flex min-w-0 flex-1 items-center gap-0.5 overflow-x-auto py-1 [scrollbar-width:none]">
            {dashboardPages.map((item) => {
                const on = item.id === page;
                const count = item.id === "needs-you" ? waiting : item.id === "security" ? urgent : 0;
                const color = item.id === "security" ? "var(--at-red)" : "var(--at-amber)";
                return (
                    <button
                        key={item.id}
                        type="button"
                        data-demo={`dash-nav-${item.id}`}
                        aria-current={on ? "page" : undefined}
                        aria-label={count ? `${item.title}, ${count} ${item.id === "security" ? "to fix now" : "waiting"}` : undefined}
                        onClick={() => setDashboardPage(item.id)}
                        className={`relative flex h-8 shrink-0 items-center gap-1.5 px-2.5 text-[13px] outline-none transition-colors duration-150 focus-visible:outline-2 focus-visible:outline-offset-[-2px] focus-visible:outline-[var(--at-accent)] ${on ? "text-[var(--at-text)]" : "text-[var(--at-soft)] hover:bg-[var(--at-tint)] hover:text-[var(--at-text)]"}`}
                        style={{ borderRadius: radius }}
                    >
                        {on ? <motion.span layoutId="dashboard-page" aria-hidden className="absolute inset-x-2.5 bottom-[4px] h-[1.5px] rounded-full" style={{ background: "var(--at-text)" }} transition={{ duration: reduced ? 0 : 0.22, ease }} /> : null}
                        <span className="relative">{item.title}</span>
                        {count ? (
                            <span aria-hidden className="relative flex h-[18px] min-w-[18px] items-center justify-center rounded-full px-[5px] text-[11.5px] font-medium tabular-nums" style={{ color, background: `color-mix(in srgb, ${color} 16%, transparent)` }}>
                                <NumberTicker value={count} duration={500} />
                            </span>
                        ) : null}
                    </button>
                );
            })}
        </nav>
    );
}

/**
 * What works right now, on every page: affectUI's Running Now. Its list pauses an agent, or opens it on the page Agents.
 * A tab narrower than 960 px keeps the whole row for the page list.
 */
function AtWork({ dash }: { dash: Dashboard }) {
    // An agent that failed needs the owner as much as one that asks: the pill then counts what the page list counts.
    const tasks: RunningTask[] = dash.leads
        .filter((agent) => agent.status === "running" || agent.status === "waiting" || agent.status === "failed" || agent.status === "paused")
        .map((agent) => ({
            id: agent.id,
            title: agent.name,
            step: agent.error ?? agent.steps.at(-1)?.label ?? agent.task,
            done: agent.steps.filter((step) => step.state === "done").length,
            total: agent.steps.length,
            state: agent.status === "waiting" || agent.status === "failed" ? "needs-you" : agent.status === "paused" ? "paused" : "running",
        }));
    const openAgent = (id: string) => {
        selectAgent(id);
        setDashboardPage("agents");
    };
    return (
        <div data-demo="dash-at-work" className="hidden shrink-0 @[960px]:block">
            <RunningNow tasks={tasks} align="end" labels={{ title: "At work", openAll: "See every agent", empty: "No agent works right now.", idle: "No agent at work" }} onPause={dash.pause} onResume={dash.resume} onOpen={openAgent} onOpenAll={() => setDashboardPage("agents")} />
        </div>
    );
}

/** The Dashboard, filling its box: a tab of the dock, or the sheet of its own window. */
export function DashboardView() {
    const page = useDashboardPage();
    const dash = useDashboard();
    const urgent = useUrgentCount();
    const Page = pages[page];
    return (
        <AuiTheme className="flex h-full min-h-0 flex-col text-[13px]" style={{ color: "var(--at-text)", ["--sb-thumb" as string]: "color-mix(in srgb, var(--at-text) 12%, transparent)" }}>
            <header className="@container relative z-20 shrink-0">
                {/* The pill on the right sits as far from the right edge as from the top (9 px in a 48 px row with a 30 px pill). */}
                <div className="flex h-12 w-full items-center gap-3 pl-6 pr-[9px]">
                    <PageList page={page} waiting={dash.needsYou.length} urgent={urgent} />
                    <AtWork dash={dash} />
                </div>
            </header>
            <div className="min-h-0 flex-1">
                <Page />
            </div>
        </AuiTheme>
    );
}

function Lights() {
    return (
        <div className="flex items-center gap-2" aria-hidden>
            <span className="size-3 rounded-full bg-[#ff5f57]" />
            <span className="size-3 rounded-full bg-[#febc2e]" />
            <span className="size-3 rounded-full bg-[#28c840]" />
        </div>
    );
}

/** The Dashboard alone in a Mac window. `?page=<id>` sets the page, `&bare` hides the theme picker (screenshots). */
export function DashboardStandalone() {
    const [ready, setReady] = useState(false);
    useEffect(() => {
        const asked = new URLSearchParams(window.location.search).get("page");
        if (dashboardPages.some((item) => item.id === asked)) setDashboardPage(asked as DashboardPageId);
        setReady(true);
    }, []);
    if (!ready) return null;
    const bare = new URLSearchParams(window.location.search).has("bare");
    return (
        <IdeProvider>
            <LookRoot className="flex h-[100dvh] min-w-[700px] flex-col overflow-hidden font-system text-[13px]" style={{ ...dataVars, background: g.window, color: g.text }}>
                <header className="flex h-11 shrink-0 items-center gap-4 pl-5 pr-4">
                    <Lights />
                    <h1 className="ml-2 text-[14px] font-semibold tracking-[-0.01em]">Dashboard</h1>
                    <span className="text-[12.5px]" style={{ color: g.mute }}>
                        Bastion
                    </span>
                </header>
                <main className="min-h-0 flex-1 px-2 pb-2">
                    <div className="h-full overflow-hidden" style={{ background: g.sheet, borderRadius: "var(--theme-panel-radius, 14px)", boxShadow: `inset 0 0 0 1px ${g.line}` }}>
                        <DashboardView />
                    </div>
                </main>
                <ThemeExplorer hidden={bare} />
                <Toast />
            </LookRoot>
        </IdeProvider>
    );
}
