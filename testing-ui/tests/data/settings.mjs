// Proves the Connection settings page works: the tag (and the red border of Production), edits (asked on Production),
// the read-only user or key, the cost cap of the warehouse, the character that splits Redis keys with its live tree,
// naming the groups of the vector map, "Forget what was learned" with its question, the settings of every kind of
// store, and the five variants. Exits with code 1 on any failure.
//   node tests/data/settings.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/settings`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(20_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
let failed = 0;

async function step(name, run) {
    try {
        await run();
        console.log(`ok    ${name}`);
    } catch (error) {
        failed++;
        console.log(`FAIL  ${name}\n      ${String(error.message).split("\n")[0]}`);
    }
}
function expect(condition, message) {
    if (!condition) throw new Error(message);
}
// The dev server is shared by many pages at once: a first load can take a while.
async function open(query) {
    await page.goto(`${base}?${query}&bare`, { waitUntil: "load", timeout: 240_000 });
    await page.locator("main").first().waitFor({ timeout: 120_000 });
    await page.waitForTimeout(400);
}
const red = () => page.locator("[data-production]").count();
const pick = (name) => page.getByRole("navigation", { name: "Connections" }).getByRole("button", { name, exact: true });
const dialog = (name) => page.getByRole("dialog", { name });

// Variant A runs every setting ----------------------------------------------------------------------------------------

await open("variant=a");

await step("tag: Local to Production turns the page red, and back asks first", async () => {
    expect((await red()) === 0, "a Local connection is framed in red");
    await page.getByRole("radiogroup", { name: "Tag of fitfight" }).getByRole("radio", { name: "Production" }).click();
    expect((await red()) === 1, "Production did not turn the page red");
    await page.getByRole("radiogroup", { name: "Tag of fitfight" }).getByRole("radio", { name: "Local" }).click();
    await dialog("Treat fitfight as Local?").getByRole("button", { name: "Treat as Local" }).click();
    expect((await red()) === 0, "back to Local kept the red border");
    expect(await page.getByRole("switch", { name: "Edits on fitfight" }).getAttribute("aria-checked") === "true", "Local did not turn edits back on");
});

await step("edits: off and on for Local, asked first on Production", async () => {
    const local = page.getByRole("switch", { name: "Edits on fitfight" });
    await local.click();
    expect((await local.getAttribute("aria-checked")) === "false", "edits did not turn off");
    await local.click();
    expect((await local.getAttribute("aria-checked")) === "true", "edits did not turn on");
    await pick("fitfight, Production").click();
    expect((await red()) === 1, "the Production connection is not framed in red");
    const prod = page.getByRole("switch", { name: "Edits on fitfight" });
    await prod.click();
    await dialog("Turn on edits for fitfight on Production?").getByRole("button", { name: "Turn on edits" }).click();
    expect((await prod.getAttribute("aria-checked")) === "true", "edits on Production did not turn on after the question");
    await page.getByText("On until this screen closes.").first().waitFor();
});

await step("read-only user found, and a read-only key added", async () => {
    await pick("fitfight, Local").click();
    await page.getByText("fitfight_readonly").first().waitFor();
    await pick("fitfight-search, Production").click();
    await page.getByRole("button", { name: "Add", exact: true }).click();
    await page.getByRole("textbox", { name: /Paste the read-only API key/ }).fill("VnVoQ2ZaRUJ6eDJPRVJ3OmtRVlR3Rw");
    await page.getByRole("button", { name: "Save" }).click();
    await page.getByText("added by you, in the Keychain of Home Mac").waitFor();
    await page.getByText("••••R3Rw").first().waitFor();
});

await step("cost cap of the warehouse follows the runs", async () => {
    await pick("fitfight-analytics, Remote").click();
    await page.getByText("None of your last 48 runs passed 10 GB.").waitFor();
    await page.getByRole("tablist", { name: "Cost cap per query" }).getByRole("tab", { name: "5 GB" }).click();
    await page.getByText(/^\d+ of your last 48 runs would have asked first/).waitFor();
});

await step("Redis keys split on “:” with a live tree", async () => {
    await pick("Upstash Redis, Remote").click();
    const field = page.getByRole("textbox", { name: "Split keys on" });
    expect((await field.inputValue()) === ":", "the split character is not “:”");
    await page.getByText("ratelimit", { exact: true }).waitFor();
    await field.fill("/");
    await page.getByText(/No key of the first 1,000 has/).waitFor();
    await field.fill(":");
    await page.getByText("ratelimit", { exact: true }).waitFor();
});

await step("naming the vector groups on and off", async () => {
    await pick("Qdrant Cloud, Remote").click();
    const names = page.getByRole("switch", { name: "Name the groups of the map" });
    expect((await names.getAttribute("aria-checked")) === "true", "naming is not on for Remote");
    await page.getByText("Long runs", { exact: true }).waitFor();
    await names.click();
    await page.getByText("Group 1", { exact: true }).waitFor();
    expect((await page.getByText("Long runs", { exact: true }).count()) === 0, "the names stayed after turning naming off");
    await names.click();
    await page.getByText("Long runs", { exact: true }).waitFor();
});

await step("Forget what was learned asks, then forgets", async () => {
    await pick("fitfight, Local").click();
    await page.getByRole("button", { name: "Forget what was learned" }).click();
    const ask = dialog("Forget what completion learned on fitfight?");
    await ask.waitFor();
    await ask.getByRole("button", { name: "Forget", exact: true }).click();
    await page.getByText("Nothing since you made it forget.").waitFor();
    expect(await page.getByRole("button", { name: "Forget what was learned" }).isDisabled(), "Forget is still offered");
});

await step("every kind of store shows its own settings", async () => {
    const own = [
        ["fitfight, Local", "Statement timeout"],
        ["Upstash Redis, Remote", "Split keys on"],
        ["Cloudflare R2, Remote", "Signed links last"],
        ["AWS S3, Production", "Delete asks for the name"],
        ["fitfight-analytics, Remote", "Cost cap per query"],
        ["fitfight_raw, Remote", "Read-only user"],
        ["fitfight-push-tokens, Remote", "A scan asks first"],
        ["fitfight-legacy, Remote", "Read-only account"],
        ["meilisearch, Local", "Search key"],
        ["fitfight-search, Production", "Read-only API key"],
        ["Qdrant Cloud, Remote", "Find similar from a sentence"],
        ["strava-webhooks-dlq, Production", "Always read only"],
        ["redpanda, Local", "Always read only"],
        ["fitfight_test, Local", "Not running"],
        ["fitfight_preview, Remote", "Needs a password"],
        ["fitfight_staging, Remote", "Could not connect"],
    ];
    for (const [name, label] of own) {
        await pick(name).click();
        await page.getByText(label, { exact: true }).first().waitFor({ timeout: 5_000 }).catch(() => {
            throw new Error(`${name} does not show “${label}”`);
        });
    }
});

// The other four variants ---------------------------------------------------------------------------------------------

await step("B: the grid lists every connection, a row opens its panel, the tag changes in place", async () => {
    await open("variant=b");
    const rows = await page.getByRole("row").count();
    expect(rows === 19, `the grid has ${rows - 1} connections, not 18`);
    await page.getByRole("row").filter({ hasText: "fitfight-analytics" }).click();
    await page.getByRole("complementary", { name: "Settings of fitfight-analytics" }).waitFor();
    await page.getByRole("row").filter({ hasText: "Supabase Postgres" }).first().click();
    await page.getByRole("button", { name: "Tag of fitfight: Local" }).click();
    await page.getByRole("menuitem", { name: /Production/ }).click();
    expect((await red()) === 1, "Production did not turn the page red");
});

await step("C: the sentences change the tag and the edits", async () => {
    await open("variant=c");
    await page.getByRole("button", { name: "Tag of fitfight: Local" }).click();
    await page.getByRole("menuitem", { name: /Production/ }).click();
    expect((await red()) === 1, "Production did not turn the page red");
    const edits = page.getByRole("switch", { name: "Edits on fitfight" });
    expect((await edits.getAttribute("aria-checked")) === "false", "Production kept edits on");
});

await step("D: a change shows its effect on the screen beside it", async () => {
    await open("variant=d");
    await page.getByRole("switch", { name: "Agents can read fitfight" }).click();
    await page.getByText("Agents cannot read it.").waitFor();
    await page.getByRole("radiogroup", { name: "Tag of fitfight" }).getByRole("radio", { name: "Production" }).click();
    expect((await red()) >= 1, "Production did not turn the page red");
    await page.getByRole("button", { name: "Connection: fitfight" }).click();
    await page.getByRole("menuitem", { name: /Upstash Redis/ }).click();
    await page.getByRole("textbox", { name: "Split keys on" }).fill("/");
    await page.getByText("Keys split into folders on “/”.").waitFor();
});

await step("E: dragging a card to Production retags it, and its sheet is framed in red", async () => {
    await open("variant=e");
    const card = page.getByRole("button", { name: "fitfight_test, Postgres in Docker, Local" });
    await card.dragTo(page.locator('section[data-tag="production"]'));
    await page.locator('section[data-tag="production"]').getByRole("button", { name: "fitfight_test, Postgres in Docker, Production" }).waitFor();
    await page.locator('section[data-tag="production"]').getByRole("button", { name: /^fitfight_test/ }).click();
    await page.getByRole("dialog", { name: "Settings of fitfight_test" }).waitFor();
    expect((await red()) === 1, "the sheet of a Production connection is not framed in red");
});

await step("all five variants open with no page error", async () => {
    for (const variant of ["a", "b", "c", "d", "e"]) {
        await open(`variant=${variant}&state=production`);
        expect((await red()) >= 1, `variant ${variant} does not frame Production in red`);
    }
});

await browser.close();
if (errors.length) {
    failed++;
    console.log(`FAIL  page errors:\n      ${[...new Set(errors)].join("\n      ")}`);
}
console.log(failed ? `\n${failed} failed` : "\nall passed");
process.exit(failed ? 1 : 0);
