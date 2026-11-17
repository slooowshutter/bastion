// Proves the Search page (12.8.3) works: the hit count and time, the search that answers as you type with highlights,
// the score bar split into its rules, a facet that filters, "Why this hit", Compare with its arrows and marks, the
// read-only settings, the indexes with their health and shards on Elasticsearch, and the five variants.
//   node tests/data/search.mjs
// Next's chunks are asked without gzip: on a busy machine the dev server takes minutes to gzip a 20 MB chunk.

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/search`;
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
await tab.route("**/_next/**", (route) => route.continue({ headers: { ...route.request().headers(), "accept-encoding": "identity" } }));
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

const open = async (query) => {
    await tab.goto(`${base}?${query}&bare`, { waitUntil: "domcontentloaded", timeout: 300_000 });
    await tab.waitForSelector("[data-score-bar], [data-compare], [data-indexes]", { timeout: 300_000 });
};
const count = async () => Number(((await tab.locator("[data-result-count]").first().textContent()) ?? "").replace(/[^\d]/g, " ").trim().split(/\s+/)[0]);
const settle = () => tab.waitForTimeout(250);

try {
    // A, Inspector ------------------------------------------------------------------------------------------------------
    await open("variant=a");
    const line = (await tab.locator("[data-result-count]").first().textContent()) ?? "";
    check(/^[\d,]+ hits? in \d+ ms$/.test(line.trim()), `the hit count and the time: "${line.trim()}"`);

    const rules = await tab.locator("[data-score-bar]").first().locator("[data-rule]").evaluateAll((parts) => parts.map((part) => part.getAttribute("data-rule")));
    check((await tab.locator("[data-hit]").count()) >= 10 && (await tab.locator("[data-hit] [data-score-bar]").count()) === (await tab.locator("[data-hit]").count()), "a score bar on each hit");
    check(rules.join(",") === "words,typo,proximity,attribute,exactness", `each bar split into its rules: ${rules.join(", ")}`);

    // Type, letter by letter: the hits answer each time, with the matched words marked.
    const box = tab.getByRole("searchbox", { name: "Search fighters" });
    await box.fill("");
    await box.pressSequentially("canal", { delay: 40 });
    await settle();
    const afterCanal = await count();
    await box.pressSequentially(" run", { delay: 40 });
    await settle();
    const afterRun = await count();
    const marks = await tab.locator("[data-hit] mark").allTextContents();
    check(afterCanal > 0 && afterRun > 0 && afterRun !== afterCanal, `it answers as you type: “canal” ${afterCanal} hits, “canal run” ${afterRun}`);
    check(marks.some((text) => /canal/i.test(text)) && marks.some((text) => /^run/i.test(text)), `highlights in the hits: ${[...new Set(marks)].slice(0, 4).join(", ")}`);

    // A facet: its values as bars with counts; a click filters on one.
    const facet = tab.locator('[data-facet="city"]').first();
    const value = await facet.getAttribute("data-facet-value");
    const facetCount = Number(((await facet.textContent()) ?? "").replace(/[^\d]/g, ""));
    await facet.click();
    await settle();
    check((await count()) === facetCount && (await tab.locator("[data-filter-chip]").count()) === 1, `the facet city = ${value} filters to its ${facetCount} hits`);
    await tab.getByRole("button", { name: `Remove the filter ${value}` }).click();
    await settle();
    check((await count()) === afterRun, "removing the filter brings the hits back");

    // Why this hit: the fifth hit against the one above it.
    await box.fill("léa runners");
    await settle();
    await tab.locator("[data-hit]").nth(6).locator("button").first().click();
    await settle();
    const why = ((await tab.locator("[data-why]").first().textContent()) ?? "").trim();
    check(/ is below .+ because /.test(why), `Why this hit: “${why}”`);
    check((await tab.locator("[data-why-panel] [data-rule-row]").count()) === 5, "the panel takes the score apart, rule by rule");

    // Compare: the same words with the draft setting (bio first), then two phrasings.
    await tab.getByRole("tab", { name: "Compare" }).click();
    await box.fill("canal runners");
    await settle();
    const moves = await tab.locator("[data-compare] [data-move]").evaluateAll((rows) => rows.map((row) => row.getAttribute("data-move")));
    const has = (kind) => moves.filter((move) => move === kind).length;
    check(has("up") > 0 && has("down") > 0, `arrows for the hits that moved: ${has("up")} up, ${has("down")} down`);
    check(has("new") > 0 && has("gone") > 0, `marks for the hits that appeared or left: ${has("new")} new, ${has("gone")} gone`);
    await tab.getByRole("tab", { name: "Another phrasing" }).click();
    const second = tab.getByRole("textbox", { name: "The other phrasing" });
    await second.fill("runners canal");
    await settle();
    check((await tab.locator('[data-compare] ol[aria-label="Compared"] li').count()) > 0, "two phrasings side by side");

    // The settings, read only.
    await tab.getByRole("tab", { name: "Settings" }).click();
    const settings = (await tab.locator("[data-settings]").textContent()) ?? "";
    check(settings.includes("Read only") && ["words", "typo", "proximity", "attribute", "exactness"].every((rule) => settings.includes(rule)) && settings.includes("Stop words"), "the settings of the index, read only, with its ranking rules");

    // The indexes: Meilisearch, then the Production Elasticsearch with its health and shards.
    await tab.locator('nav[aria-label="Indexes"] > button').click();
    const meili = (await tab.locator("[data-indexes]").textContent()) ?? "";
    check(meili.includes("fighters") && meili.includes("2,410") && meili.includes("3.1 MB") && meili.includes("640"), "the Meilisearch indexes with their counts and sizes");
    await tab.getByRole("button", { name: "Switch connection" }).click();
    await tab.getByRole("menuitem").filter({ hasText: "Elasticsearch" }).click();
    await settle();
    await tab.locator('nav[aria-label="Indexes"] > button').click();
    const elastic = (await tab.locator("[data-indexes]").textContent()) ?? "";
    check(elastic.includes("Yellow") && elastic.includes("Why yellow") && elastic.includes("112,418"), "the Elasticsearch indexes with their health");
    check((await tab.locator('[data-shard="unassigned"]').count()) === 1 && (await tab.locator('[data-shard="primary"]').count()) === 6, "the shards drawn, with the unassigned replica of fighters-v7");

    // B, C, D, E -------------------------------------------------------------------------------------------------------
    await open("variant=b");
    await tab.locator("[data-hit]").nth(1).hover();
    await tab.locator("[data-hit]").nth(1).getByRole("button", { name: "Why this hit" }).click();
    await settle();
    check((await tab.locator("[data-why]").count()) === 1, "B: a hit opens its reasons under itself");

    await open("variant=c");
    check((await tab.locator('[role="grid"] [data-heat="typo"]').count()) > 5 && (await tab.locator("[data-why-panel] [data-why]").count()) === 1, "C: the grid with a column per rule, and the drawer");

    await open("variant=d");
    await tab.waitForSelector("[data-compare]", { timeout: 60_000 });
    check((await tab.locator("[data-draft-editor]").count()) === 1 && (await tab.locator("[data-compare] [data-move]").count()) > 0, "D: the bench, both searches and the draft");
    await tab.getByRole("button", { name: "Move bio down" }).click();
    await settle();
    check((await tab.locator("[data-compare] [data-move]").count()) > 0, "D: moving a field reruns the draft side");

    await open("variant=e");
    await tab.locator("[data-hit]").nth(2).getByRole("button", { name: "Why this hit" }).click();
    await settle();
    check((await tab.locator('[role="dialog"] [data-why]').count()) === 1, "E: the reasons open in a sheet");
    await tab.keyboard.press("Escape");
} catch (error) {
    failures.push(String(error));
    console.log(`FAIL ${error}`);
}

await browser.close();
if (errors.length) {
    console.log(`\npage errors (${errors.length}):`);
    for (const error of [...new Set(errors)].slice(0, 10)) console.log(`  ${error}`);
}
console.log(failures.length || errors.length ? `\n${failures.length} failed, ${errors.length} page errors` : "\nAll checks passed.");
process.exit(failures.length || errors.length ? 1 : 0);
