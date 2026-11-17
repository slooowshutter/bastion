// Proves the page "Vectors, the collection and its checks" (12.8.4) works: the collection, the grid of points, the 214
// near duplicates side by side, the empty and broken points, the search quality check, "Explore from here" hop by hop,
// the app's questions on the map with their holes, the pgvector tab, and all five variants.
//   node tests/data/vectors-checks.mjs        (the dev server must run on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/vectors-checks`;
const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
tab.setDefaultTimeout(90_000);
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};
const open = async (query) => {
    await tab.goto(`${base}?${query}&bare`, { waitUntil: "load", timeout: 180_000 });
    await tab.waitForFunction(() => (document.querySelector("main")?.textContent?.length ?? 0) > 120, null, { timeout: 180_000 });
};
const visible = async (text, exact = false) => (await tab.getByText(text, { exact }).first().isVisible().catch(() => false));
const waitText = async (text) => tab.getByText(text).first().waitFor({ state: "visible" }).then(() => true).catch(() => false);

try {
    // A: the report. The collection first.
    await open("variant=a");
    check(await waitText("48,000 notes from Strava activities"), "A opens on the report");
    for (const text of ["Green, ready to search", "2, replicated once", "1,536 numbers, Cosine", "384 numbers, Cosine", "Named vectors", "Payload indexes", "distance_km", "47,212 points"]) check(await visible(text), `the collection shows "${text}"`);

    // The 214 near duplicates, two by two, side by side.
    check(await visible("214 near duplicates"), "the near duplicates say 214");
    await tab.getByRole("button", { name: "Show all 214 pairs" }).click();
    const pairs = tab.locator("[data-pair]");
    check((await pairs.count()) === 214, `all 214 pairs are listed (${await pairs.count()})`);
    const first = pairs.first();
    const [original, copy] = [await first.locator("[data-side=original]").boundingBox(), await first.locator("[data-side=copy]").boundingBox()];
    check(Boolean(original && copy && Math.abs(original.y - copy.y) < 2 && copy.x > original.x + original.width), "a pair shows its original and its copy side by side");
    check((await first.textContent()).includes("same payload"), "a pair says its payload is the same");

    // Empty and broken points.
    await tab.getByRole("button", { name: /^Empty and broken/ }).click();
    check(await waitText("15 points are empty or broken"), "the broken points are counted");
    for (const text of ["Empty text", "A vector of zeros", "No source in the payload"]) check(await visible(text, true), `the broken kind "${text}" is listed`);

    // Search quality, and a run with another ef.
    check(await visible("The fast search finds 97 of the exact top 10"), 'the quality check says "finds 97 of the exact top 10"');
    check((await tab.locator('[aria-label^="The 100 samples"] [role=gridcell]').count()) === 100, "the 100 samples are drawn");
    await tab.getByRole("tab", { name: "ef 256" }).click();
    check(await waitText("Comparing"), "Run with ef 256 compares the samples again");
    check(await waitText("The fast search finds 99 of the exact top 10"), "ef 256 finds 99");

    // The app's questions on the map, with the holes.
    check(await visible("3 of the app's 12 questions land where no note is"), "the questions say 3 holes");
    check(await tab.locator('canvas[aria-label^="The map of activity_notes with the app"]').isVisible(), "the questions are drawn on the map");
    check((await tab.locator("svg").getByText("what to eat before a long run").count()) > 0, "a hole is labelled on the map");
    await tab.getByRole("button", { name: /^sleep and recovery/ }).last().click();
    check(await waitText("What “sleep and recovery” returns"), "a question shows what it returns");

    // The grid of points: rows, a filter, Load more, a point in full.
    await tab.getByRole("tab", { name: "Points" }).click();
    check(await waitText("Showing 200 of 48,000 points"), "the grid shows the first 200 points");
    check((await tab.locator('[role=grid] [role=row]').count()) > 20, "the grid draws its rows");
    await tab.getByRole("button", { name: "Load more" }).click();
    check(await waitText("Showing 400 of 48,000 points"), "Load more loads 200 more");
    await tab.getByRole("button", { name: "Filter by sport_type" }).click();
    await tab.getByRole("menuitem", { name: /^Swim/ }).click();
    check(await waitText("4,022 points"), "the filter sport_type = Swim counts 4,022 points");
    await tab.locator("[role=grid] [role=row]").nth(1).click();
    check(await waitText("Nearest 10"), "a click on a row opens the point with its 10 nearest");

    // Explore from here: the graph, hop by hop.
    await tab.getByRole("button", { name: "Explore from here" }).click();
    const nodes = tab.locator('svg[aria-label^="The graph of neighbors"] g[role=button]');
    await nodes.first().waitFor();
    const hop1 = await nodes.count();
    check(hop1 === 9 && (await visible("Hop 1, from")), `hop 1 shows the point and its 8 neighbors (${hop1})`);
    await tab.locator('aside[aria-label="The current hop"] ol button').nth(3).click();
    check(await waitText("Hop 2, from"), "a click on a neighbor opens hop 2");
    check((await nodes.count()) > hop1, `hop 2 adds its neighbors to the graph (${await nodes.count()})`);
    await tab.getByRole("button", { name: "Back one hop" }).click();
    check(await waitText("Hop 1, from"), "Back one hop goes back");

    // The pgvector tab, on Production.
    await tab.getByRole("tab", { name: "pgvector" }).click();
    check(await waitText("1,246,018 of 1,284,331 rows have a vector"), "pgvector shows the rows with a vector");
    for (const text of ["strava_activities.embedding", "vector(1536)", "strava_activities_embedding_idx", "HNSW, m 16, ef_construction 64", "Rows without a vector"]) check(await visible(text), `pgvector shows "${text}"`);
    check(await visible("Production"), "pgvector says it is Production");

    // B: the source list.
    await open("variant=b");
    check(await waitText("214 near duplicates"), "B opens on the near duplicates");
    check(await visible("Pair 1 of 214"), "B reads the chosen pair in its inspector");
    await tab.getByRole("button", { name: /Search quality/ }).click();
    check(await waitText("The fast search finds 97 of the exact top 10"), "B opens the quality check from its tree");

    // C: points first, the checks as lenses.
    await open("variant=c");
    check(await waitText("All points"), "C opens on the grid of points");
    await tab.getByRole("tab", { name: /^Near duplicates/ }).click();
    check(await waitText("Pair 1 of 214"), "C's duplicates lens shows the pairs, the first one read");
    await tab.getByRole("tab", { name: /^The app's questions/ }).click();
    check(await waitText("3 questions land where no note is"), "C's questions lens shows the holes");

    // D: on the map.
    await open("variant=d");
    check(await waitText("The nine groups"), "D opens on the map with its groups named");
    await tab.getByRole("tab", { name: /Near duplicates/ }).click();
    check(await waitText("Each ring is a copy"), "D draws the copies on the map");
    await tab.getByRole("tab", { name: /Empty and broken/ }).click();
    check(await waitText("3 vectors of zeros"), "D draws the broken points on the map");

    // E: the checks as a run, each in a sheet.
    await open("variant=e");
    check(await waitText("4 checks, 3 to look at"), "E opens on the run of checks");
    await tab.getByRole("button", { name: /Near duplicates/ }).click();
    check(await waitText("214 near duplicates"), "E opens a check in a sheet");
    await tab.keyboard.press("Escape");
    await tab.getByRole("button", { name: "Run all again" }).click();
    check(await waitText("Running near duplicates"), "Run all again runs the checks one after the other");
    check(await waitText("Checked just now"), "the run ends");
} catch (error) {
    failures.push(error.message.split("\n")[0]);
    console.log(`FAIL ${error.message.split("\n")[0]}`);
}

if (errors.length) {
    console.log(`\npage errors:\n  ${[...new Set(errors)].join("\n  ")}`);
    failures.push("page errors");
}
await browser.close();
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
