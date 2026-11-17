// Proves "Warehouse results" works: a profile above each result column (histogram or top values, NULLs, distinct
// count, the exact numbers on hover); "Chart" draws the line of active fighters per day and the bars of fights by sport,
// and its type and axes change; the plan shows its stages left to right with the slowest marked; the jobs show the
// cost per day as bars on top, and a click on a day or a failed run answers; and the five variants open clean.
//   node tests/data/warehouse-pictures.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/warehouse-pictures`;
const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};
const open = async (variant, state) => {
    await tab.goto(`${base}?variant=${variant}${state ? `&state=${state}` : ""}&bare`, { waitUntil: "domcontentloaded", timeout: 120_000 });
    await tab.waitForSelector("main [role], main section, main article", { timeout: 120_000 });
    await tab.waitForTimeout(500);
};
const chart = () => tab.locator("[data-chart]").first();
const chartKind = () => chart().getAttribute("data-chart");
const tip = () => tab.locator("[data-tip]").first();
const hoverChart = async (x = 0.5) => {
    const box = await chart().boundingBox();
    await tab.mouse.move(box.x + box.width * x, box.y + box.height * 0.5);
    await tab.waitForTimeout(150);
};
const pick = async (picker, item) => {
    await tab.getByRole("button", { name: picker, exact: true }).first().click();
    await tab.getByRole("menuitem", { name: item }).first().click();
    await tab.waitForTimeout(200);
};

// Profiles above each column ------------------------------------------------------------------------------------------
await open("a", "rows");
const profiles = tab.getByRole("button", { name: /^Profile of / });
check((await profiles.count()) === 8, `a profile above each of the 8 columns of today's events (${await profiles.count()})`);
const engagement = await tab.getByRole("button", { name: "Profile of engagement_ms" }).innerText();
check(/\d+(\.\d)?% NULL/.test(engagement) && /distinct/.test(engagement), `engagement_ms: a histogram with its NULLs and distinct count (${engagement.replace(/\n/g, " | ")})`);
check((await tab.getByRole("button", { name: "Profile of engagement_ms" }).locator("span.rounded-t-\\[2px\\]").count()) > 10, "engagement_ms draws a histogram");
const eventName = await tab.getByRole("button", { name: "Profile of event_name" }).innerText();
check(eventName.includes("screen_view") && eventName.includes("No NULL") && eventName.includes("6 distinct"), `event_name: its top values (${eventName.replace(/\n/g, " | ")})`);
await tab.getByRole("button", { name: "Profile of engagement_ms" }).hover();
await tab.waitForTimeout(500);
const exact = await tab.getByRole("tooltip").first().innerText().catch(() => "");
check(exact.includes("Min") && exact.includes("Max") && exact.includes("Median") && exact.includes("Distinct"), `hover gives min, max and the exact counts (${exact.replace(/\n/g, " | ").slice(0, 120)})`);
await tab.mouse.move(5, 5);
await tab.getByRole("button", { name: "Sort by engagement_ms" }).click();
const cell = async (row) => Number((await tab.locator(`[role="row"][aria-rowindex="${row}"] [role="gridcell"]`).last().innerText()).replace(/,/g, ""));
const [one, two, three] = [await cell(2), await cell(3), await cell(4)];
check((await tab.locator('[role="columnheader"][aria-sort="ascending"]').count()) === 1 && one <= two && two <= three, `a click on a column name sorts the rows (${one}, ${two}, ${three})`);

// Chart: the line of active fighters, the bars of fights by sport, the type and the axes ----------------------------------
await open("a", "chart");
check((await chartKind()) === "line", "Chart opens on the line of active fighters per day");
check(await tab.getByRole("heading", { name: "Active fighters per day" }).isVisible(), "its heading names it");
check((await chart().innerText()).includes("FitFight 3.0 launch"), "the launch day is marked on the line");
await hoverChart(0.5);
check((await tip().innerText().catch(() => "")).includes("active_fighters"), `the crosshair answers with the day and its value (${(await tip().innerText().catch(() => "")).replace(/\n/g, " ")})`);
await chart().focus();
await tab.keyboard.press("ArrowLeft");
check(await tip().isVisible(), "the arrow keys walk the points");
await tab.getByRole("radio", { name: "Bars" }).click();
check((await chartKind()) === "bars", "the type changes to bars");
await tab.getByRole("radio", { name: "Scatter" }).click();
check((await chartKind()) === "scatter", "the type changes to a scatter");

await tab.getByRole("tab", { name: "Fights by sport" }).click();
await tab.waitForTimeout(200);
const sports = await chart().innerText();
check((await chartKind()) === "bars" && sports.includes("Steps (any)") && sports.includes("412"), `Fights by sport draws bars (${sports.replace(/\n/g, " ").slice(0, 80)})`);
check(await tab.getByRole("radio", { name: "Line" }).isDisabled(), "a line is refused for a category across, and says why");

await tab.getByRole("tab", { name: "Today's events, a sample" }).click();
await tab.waitForTimeout(200);
check((await chartKind()) === "line", "today's events: a time and a count give a line");
await pick("Across", "event_name");
check((await chartKind()) === "bars" && (await chart().innerText()).includes("screen_view"), "changing the column across to event_name makes bars");
await pick("Across", "event_timestamp");
await pick("Group by", "os");
const legend = await tab.getByRole("list", { name: "Legend" }).first().innerText();
check(legend.includes("iOS") && legend.includes("Android"), `grouping by os gives a series each, with a legend (${legend.replace(/\n/g, " ")})`);
await pick("Up", "engagement_ms");
check((await tab.getByRole("heading", { level: 2 }).filter({ hasText: "engagement_ms" }).count()) > 0, "the axis up changes to engagement_ms");

await tab.getByRole("button", { name: "Send to agent" }).first().click();
await tab.waitForTimeout(300);
check((await tab.getByRole("status").allInnerTexts()).some((text) => text.includes("Added to the chat: Chart")), "Send to agent puts the chart in the chat");

// The plan: stages left to right, the slowest marked -----------------------------------------------------------------
await open("a", "plan");
const stages = tab.getByRole("listitem").filter({ hasText: /^S0/ });
const count = await stages.count();
check(count === 5, `five stages (${count})`);
const xs = [];
for (let i = 0; i < count; i++) xs.push((await stages.nth(i).boundingBox()).x);
check(xs.every((x, i) => !i || x > xs[i - 1]), "the stages run left to right");
const slow = await stages.filter({ hasText: "Slowest" }).innerText();
check(slow.includes("Aggregate") && slow.includes("3.9 s") && slow.includes("Spilled to disk"), `the slowest stage is marked, and it says it spilled (${slow.replace(/\n/g, " ").slice(0, 90)})`);

// Jobs: the cost per day as bars on top, then the runs ---------------------------------------------------------------
await open("a", "jobs");
const days = tab.getByRole("button", { name: /^(Today|Yesterday|\w+day \d+ \w+): / });
check((await days.count()) === 14, `one bar for each of the last 14 days (${await days.count()})`);
const top = (await days.first().boundingBox()).y;
const firstJob = (await tab.getByRole("button", { name: /SELECT/ }).first().boundingBox()).y;
check(top < firstJob, "the cost bars sit on top of the runs");
check((await tab.getByText("From cache, free").count()) > 0, "a run from the cache says it was free");
await days.nth(12).hover();
check((await tip().innerText().catch(() => "")).includes("runs"), "hovering a day gives its cost and runs");
await days.nth(12).click();
check(await tab.getByRole("button", { name: "Show every day" }).isVisible(), "a click on a day lists its runs only");
await tab.getByRole("button", { name: "Show every day" }).click();
await tab.getByRole("radio", { name: "Agents" }).click();
const runs = tab.getByRole("button", { name: /SELECT/ });
check((await runs.count()) > 0 && (await runs.filter({ hasText: "Marc" }).count()) === 0 && (await runs.filter({ hasText: "Claude" }).count()) === (await runs.count()), "the filter keeps the agents' runs only");
await tab.getByRole("radio", { name: "Everyone" }).click();
await tab.getByRole("button", { name: /SELECT sport, COUNT/ }).filter({ hasText: "Unrecognized name" }).first().click();
check(await tab.getByText("Unrecognized name: event_nam; Did you mean event_name?").last().isVisible(), "a failed run opens with its error");

// The five variants ---------------------------------------------------------------------------------------------------
const expect = {
    a: async () => (await chartKind()) === "line",
    b: async () => (await chartKind()) === "line" && (await tab.getByRole("button", { name: /^Profile of / }).count()) === 2 && (await tab.getByText("Slowest").count()) > 0 && (await tab.getByRole("heading", { name: "Jobs" }).count()) > 0,
    c: async () => (await tab.getByRole("button", { name: /^Profile of / }).count()) === 8 && (await chartKind()) === "line" && (await tab.getByText("Slowest").count()) > 0,
    d: async () => (await chartKind()) === "line" && (await tab.getByRole("button", { name: /^Profile of / }).count()) === 2,
    e: async () => (await tab.getByRole("button", { name: /^(Today|Yesterday|\w+day \d+ \w+): / }).count()) === 14,
};
for (const variant of ["a", "b", "c", "d", "e"]) {
    await open(variant);
    check(await expect[variant](), `variant ${variant} opens with its pictures`);
}
// The rows of D slide up; a run of E opens beside the list.
await open("d");
await tab.getByRole("button", { name: /^Rows/ }).click();
await tab.waitForTimeout(300);
check((await tab.getByRole("grid").count()) === 1, "d: the rows slide up in their drawer");
await open("e");
await tab.getByRole("button", { name: /SELECT DATE\(event_timestamp, 'Europe\/Paris'\)/ }).first().click();
await tab.waitForTimeout(300);
check((await chartKind()) === "line", "e: a run opens beside the list, on its chart");

await browser.close();
if (errors.length) console.log(`\npage errors:\n  ${[...new Set(errors)].join("\n  ")}`);
if (failures.length || errors.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
