// Proves the Schema picture of strava_webhooks_raw works (12.8.2, page 13 of the Data area):
// every field as a dotted path with a bar split by type and how often it is missing; its values as a histogram, top
// values, a timeline and a small map; event_time orange; a click on its orange part keeps those documents; "Send to
// agent" sends the shape and them; the same in all five variants.
//   node tests/data/documents-shape.mjs
// Exits 1 on any failure. The dev server must run on port 55000.

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/documents-shape`;
const paths = [
    "_id", "aspect_type", "event_time", "object_id", "object_type", "owner_id", "subscription_id", "received_at",
    "activity", "activity.name", "activity.sport_type", "activity.distance", "activity.moving_time", "activity.start_date",
    "activity.start_latlng", "activity.map", "activity.map.id", "activity.map.summary_polyline", "activity.average_heartrate",
    "processing", "processing.status", "processing.attempts", "processing.took_ms", "processing.error",
    "updates", "updates.type", "updates.private", "updates.title",
];
const orange = "rgb(242, 166, 90)";
const drift = /^event_time is string in 31 documents, 3 percent/;
const sentToast = "Added to the chat: strava_webhooks_raw: event_time, 3% strings";
// Where each variant shows the documents of the filter.
const scopes = {
    a: 'aside[aria-label="Documents of the filter"]',
    b: 'section[aria-label="Documents of the filter"]',
    c: 'section[aria-label^="The field"]',
    d: 'article[data-path="event_time"]',
    e: 'aside[aria-label="Documents of the filter"]',
};

const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(120_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("response", (response) => response.status() >= 400 && !response.url().includes("favicon") && errors.push(`${response.status()} ${response.url()}`));
const open = async (variant) => {
    await page.goto(`${base}?variant=${variant}&bare`, { waitUntil: "commit", timeout: 300_000 });
    await page.getByText("strava_webhooks_raw", { exact: true }).first().waitFor({ timeout: 300_000 });
};

try {
    // A, the field list: every field, the bars, the words, the charts.
    await open("a");
    const listed = await page.$$eval("[title]", (elements) => elements.map((element) => element.getAttribute("title")));
    const missingPaths = paths.filter((path) => !listed.includes(path));
    check(missingPaths.length === 0, `every field is listed as a dotted path${missingPaths.length ? `, missing: ${missingPaths.join(", ")}` : ""}`);
    check((await page.locator('[role="group"][aria-label="Types of event_time"] button').count()) === 2, "event_time has a bar split in two types, int and string");
    check((await page.locator('[role="group"][aria-label="Types of updates"] button').count()) === 2, "updates has a bar with its type and the documents without it");
    check(await page.getByText("Missing in 81 percent").first().isVisible(), '"Missing in 81 percent" for updates');
    check((await page.getByText("Missing in 12 percent").count()) > 0, '"Missing in 12 percent" for activity.map');
    check((await page.locator('[aria-label^="Values of activity.distance"] button').count()) >= 10, "activity.distance has a histogram");
    check((await page.getByRole("button", { name: /^aspect_type is "create" in 777 documents/ }).count()) === 1, "aspect_type has its top values");
    check((await page.locator('[aria-label^="Values of activity.start_date"] button').count()) >= 20, "activity.start_date has a timeline by month");
    await page.locator('[data-path="activity.start_latlng"]').scrollIntoViewIfNeeded();
    check((await page.locator('svg[aria-label^="Where activity.start_latlng starts: Paris"]').count()) === 1, "activity.start_latlng has a small map");
    const nameColor = await page.locator('[title="event_time"] span').last().evaluate((element) => getComputedStyle(element).color);
    check(nameColor === orange, `event_time is orange (${nameColor})`);
    const partColor = await page.getByRole("button", { name: drift }).first().locator("span").evaluate((element) => getComputedStyle(element).backgroundColor);
    check(partColor === orange, "the string part of its bar is orange");

    // Every variant: event_time orange, a click on the orange part keeps the 146 documents, "Send to agent" sends them.
    for (const variant of ["a", "b", "c", "d", "e"]) {
        if (variant !== "a") await open(variant);
        await page.getByRole("button", { name: drift }).first().click();
        const scope = page.locator(scopes[variant]).first();
        await scope.getByText("146 documents in the collection, 31 of them in the sample").waitFor();
        check(true, `${variant}: the orange part keeps the 146 documents where event_time is a string`);
        const cards = scope.locator("article");
        const first = await cards.first().innerText();
        check(/event_time\s+"\d{10}"/.test(first), `${variant}: a kept document has event_time as a string`);
        check((await scope.getByText('{ "event_time": { "$type": "string" } }').count()) === 1, `${variant}: the query of the filter is shown`);
        await scope.getByRole("button", { name: "Send to agent" }).click();
        await page.getByText(sentToast).waitFor({ timeout: 10_000 });
        check(true, `${variant}: Send to agent puts "strava_webhooks_raw: event_time, 3% strings" in the chat`);
    }

    // E keeps the documents on top of the code: Escape closes them.
    await page.keyboard.press("Escape");
    check((await page.locator(scopes.e).count()) === 0, "e: Escape closes the documents");
} catch (error) {
    failures.push(error.message.split("\n")[0]);
    console.log(`FAIL ${error.message.split("\n")[0]}`);
}

const real = errors.filter((error) => !error.includes("Loading chunk"));
check(real.length === 0, `no page errors${real.length ? `: ${[...new Set(real)].slice(0, 5).join(" | ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
