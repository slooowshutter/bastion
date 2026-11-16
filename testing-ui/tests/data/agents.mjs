// Proves "With the agents" works: Send to agent from each kind of store and the tags it puts in the composer and in a
// sent message, removing a tag, the warning before Production rows go to the model vendor, the approval card of an
// agent's read-only query (query, connection and tag, rows, the cost of a warehouse) with Allow and Deny, and all five variants.
//   node tests/data/agents.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/agents`;
const labels = {
    structure: "fights: structure",
    rows: "fight_members: 20 rows",
    "redis-key": "session:8f2c1a7e: hash, 14 fields",
    object: "avatars/a3f9e1c2.png",
    job: "strava-sync job 184213: failed",
    chart: "Chart: active fighters per day",
    shape: "strava_webhooks_raw: event_time, 3% strings",
    points: "activity_notes: 38 points",
};

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
let failures = 0;
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures++;
};

/** Opens the page and waits for its composer; other pages of the area may be mid-build, so it tries again. */
async function open(query) {
    for (let attempt = 0; attempt < 6; attempt++) {
        try {
            await page.goto(`${base}?${query}&bare`, { waitUntil: "load", timeout: 60_000 });
            await page.waitForSelector("[data-composer]", { timeout: 20_000 });
            return;
        } catch {
            await page.waitForTimeout(5_000);
        }
    }
    throw new Error(`The page did not open: ${query}`);
}
const composer = () => page.locator("[data-composer]");
const chipsInComposer = () => composer().locator('[aria-label="Tags in the message"] [title]').allInnerTexts();

// 1. The composer, its tags, and removing one -----------------------------------------------------------------------------
await open("variant=a");
let chips = await chipsInComposer();
check(chips.includes(labels.structure) && chips.includes(labels.rows), "the composer opens with two tags");
await composer().getByRole("button", { name: `Remove ${labels.structure}` }).click();
chips = await chipsInComposer();
check(!chips.includes(labels.structure), "the x of a tag removes it from the composer");
check((await page.locator('[data-source="structure"] .agents-send-structure').count()) === 1, "its card offers Send to agent again");

// 2. Send to agent from each kind of store -----------------------------------------------------------------------------------
for (const id of ["structure", "redis-key", "object", "job", "chart", "shape", "points"]) {
    await page.locator(`.agents-send-${id}`).click();
    await page.waitForTimeout(150);
    check((await chipsInComposer()).includes(labels[id]), `Send to agent puts "${labels[id]}" in the composer`);
}

// 3. Production rows: the warning first, Cancel sends nothing, Send to Anthropic sends -----------------------------------------
await page.locator('[data-source="rows"]').getByRole("tab", { name: /Production/ }).click();
await page.locator(".agents-send-rows").click();
const sheet = page.getByRole("dialog", { name: "Send Production data to the agent?" });
check(await sheet.isVisible(), "Production rows ask before they go");
check((await sheet.innerText()).includes("Anthropic"), "the warning names the model vendor");
await sheet.getByRole("button", { name: "Cancel" }).click();
check((await page.getByRole("dialog").count()) === 0 && (await page.locator(".agents-send-rows").count()) === 1, "Cancel closes it and sends nothing");
await page.locator(".agents-send-rows").click();
await page.getByRole("button", { name: "Send to Anthropic" }).click();
await page.waitForTimeout(150);
chips = await chipsInComposer();
check(chips.filter((label) => label === labels.rows).length === 1, "Send to Anthropic puts the rows in the composer, once");
check(Object.values(labels).every((label) => chips.includes(label)), "the composer holds all eight tags");

// 4. Backspace in an empty box removes the last tag, as a block; then the message goes with its tags ---------------------------------
const box = composer().getByRole("textbox", { name: "Message" });
await box.click();
await box.press("Backspace");
chips = await chipsInComposer();
check(chips.length === 7 && !chips.includes(labels.rows), "Backspace removes the last tag as one block");
await page.locator(".agents-send-rows").click();
await page.getByRole("button", { name: "Send to Anthropic" }).click();
await box.fill("Why does job 184213 fail, and what do these tell you?");
await box.press("Enter");
await page.waitForTimeout(250);
const sent = page.locator('[data-message="user"]').last();
const sentChips = await sent.locator('[aria-label="Sent with this message"] [title]').allInnerTexts();
check(Object.values(labels).every((label) => sentChips.includes(label)), "the sent message carries the eight tags");
check((await sent.innerText()).includes("Why does job 184213 fail"), "and the text under them");
check((await chipsInComposer()).length === 0, "the composer is empty after sending");
check(await page.getByText("Opus 5.5 is working").isVisible(), "the agent works on it");

// 5. The approval card of a read-only query: Local, then Production, then the warehouse ----------------------------------------------
await open("variant=a");
const local = page.locator('[data-ask="local"][data-answer="pending"]');
const localText = await local.innerText();
check(localText.includes("Run a read-only query") && localText.includes("FROM strava_activities") && localText.includes("on fitfight") && localText.includes("Local") && localText.includes("50 rows"), "the card shows the query, the connection, its tag and the row count");
await local.getByRole("button", { name: "Allow", exact: true }).click();
check((await page.locator('[data-ask="local"][data-answer="allowed"]').innerText()).includes("Allowed on fitfight"), "Allow cools the card to one line");
check(await page.getByText("All 50 private activities on Local have no").isVisible(), "the agent goes on with the result");
const production = page.locator('[data-ask="production"][data-answer="pending"]');
const productionText = await production.innerText();
check(productionText.includes("Production") && productionText.includes("1 row") && productionText.includes("Anthropic"), "the Production card says where the result goes");
check((await production.getByRole("button", { name: "Always allow" }).count()) === 0, "Production never offers Always allow");
await production.getByRole("button", { name: "Deny" }).click();
check((await page.locator('[data-ask="production"][data-answer="denied"]').innerText()).includes("Denied"), "Deny refuses the query");
check(await page.getByText("I will not read Production").isVisible(), "the agent goes on without it");

await page.getByRole("tab", { name: "Admin charts" }).click();
const warehouse = page.locator('[data-ask="warehouse"][data-answer="pending"]');
const warehouseText = await warehouse.innerText();
check(warehouseText.includes("on fitfight-analytics") && warehouseText.includes("Remote") && warehouseText.includes("90 rows") && warehouseText.includes("Reads 4.2 GB, about 3 cents"), "a warehouse card shows its cost");
await warehouse.getByRole("button", { name: "Always allow" }).click();
check((await page.locator('[data-ask="warehouse"][data-answer="always"]').innerText()).includes("Always allowed on fitfight-analytics"), "Always allow is remembered on the card");

await open("variant=a");
await page.locator('[data-ask="local"]').getByRole("button", { name: "Deny" }).click();
check(await page.getByText("Then I will not read the database").isVisible(), "denying the first query keeps the agent off the database");

// 6. All five variants, each sending a chart from its own place ------------------------------------------------------------------------
for (const variant of ["a", "b", "c", "d", "e"]) {
    await open(`variant=${variant}`);
    if (variant === "b") await page.locator('[role="option"][data-source="chart"]').click();
    if (variant === "c") await page.locator('article[data-source="chart"]').hover();
    if (variant === "d") await page.locator('nav[aria-label="Stores"] [data-source="chart"]').click();
    if (variant === "e") {
        await page.getByRole("button", { name: "Choose what to send" }).click();
        await page.getByRole("menuitem", { name: /Active fighters per day/ }).click();
    }
    await page.locator(".agents-send-chart").click();
    await page.waitForTimeout(150);
    check((await chipsInComposer()).includes(labels.chart), `variant ${variant}: Send to agent on the chart reaches the composer`);
    check((await page.locator('[data-ask="local"][data-answer="pending"]').count()) === 1, `variant ${variant}: the approval card waits in the chat`);
}

await browser.close();
const real = errors.filter((message) => !message.includes("Hydration"));
check(real.length === 0, `no page errors${real.length ? `: ${real.slice(0, 3).join(" | ")}` : ""}`);
console.log(failures ? `\n${failures} failed` : "\nall passed");
process.exit(failures ? 1 : 0);
