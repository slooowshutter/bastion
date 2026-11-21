// Proves the Documents page (12.8.2) works: the three views of strava_webhooks_raw (cards with folded JSON, the grid
// with a {…} that opens, raw JSON); the query bar completing dotted field names, then values, then operators, with the
// keys; the three aggregation stages each with its preview; the indexes with the unused one in orange; Firestore's
// columns (collection, document, sub-collection); DynamoDB read by key and by index, and the warning before a scan
// with its read units; then all five variants. One page load: the dev server is shared and slow to compile.
//   node tests/data/documents.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/documents`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(60_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (message) => message.type() === "error" && !/404|favicon|hot-update/.test(message.text()) && errors.push(message.text()));

let failed = 0;
async function step(name, run) {
    try {
        await run();
        console.log(`ok    ${name}`);
    } catch (error) {
        failed++;
        console.log(`FAIL  ${name}\n      ${String(error.message ?? error).split("\n")[0]}`);
    }
}
const expect = (condition, message) => {
    if (!condition) throw new Error(message);
};
const filter = () => page.getByRole("textbox", { name: "Filter", exact: true }).first();
const menu = () => page.getByRole("listbox", { name: "Suggestions" });
const picked = async () => (await menu().getByRole("option", { selected: true }).textContent())?.trim() ?? "";
const pickVariant = async (name) => {
    await page.keyboard.press("Escape");
    await page.click('[aria-haspopup="listbox"]');
    await page.click(`[role="option"]:has-text("${name}")`);
    await page.waitForTimeout(400);
};

await page.goto(`${base}?variant=a`, { waitUntil: "load", timeout: 300_000 });
await page.getByRole("navigation", { name: "Stores" }).waitFor({ timeout: 200_000 });

await step("cards: a document reads as a card, its nested objects folded, and unfolds in place", async () => {
    const card = page.getByRole("article").first();
    const fold = card.getByRole("button", { name: "Unfold activity" });
    await fold.waitFor();
    expect((await card.getByRole("button", { name: "Fold activity" }).count()) === 0, "activity starts open");
    await fold.click();
    await card.getByRole("button", { name: "Fold activity" }).waitFor();
    expect(await card.getByText("sport_type", { exact: true }).isVisible(), "sport_type not shown after unfolding");
});

await step("grid: the shared fields as columns, a {…} that opens its object", async () => {
    await page.getByRole("tab", { name: "Grid" }).click();
    for (const column of ["aspect_type", "event_time", "received_at", "processing"]) await page.getByRole("columnheader", { name: new RegExp(column) }).first().waitFor();
    expect(!(await page.getByRole("columnheader", { name: /updates/ }).count()), "updates is in 19 percent only: not a shared column");
    await page.locator("[data-nested]").first().click();
    const dialog = page.getByRole("dialog");
    await dialog.waitFor();
    expect(/fields/.test(await dialog.textContent()), "the {…} popover shows no fields");
    await page.keyboard.press("Escape");
});

await step("raw JSON: the result as Extended JSON", async () => {
    await page.getByRole("tab", { name: "JSON" }).click();
    const raw = page.getByRole("region", { name: "Raw JSON" });
    await raw.waitFor();
    const text = await raw.textContent();
    expect(text.includes('"$oid"') && text.includes('"processing"'), "no Extended JSON in the raw view");
    await page.getByRole("tab", { name: "Cards" }).click();
});

await step("query bar: dotted field names, moved with the keys, taken with Tab, then their values", async () => {
    const box = filter();
    await box.click();
    await box.press("End");
    await box.press("Backspace");
    await box.pressSequentially(', "activity.s', { delay: 30 });
    await menu().waitFor();
    expect((await picked()).includes("activity.sport_type"), `first row is ${await picked()}`);
    await box.press("ArrowDown");
    expect((await picked()).includes("activity.start_date"), `ArrowDown gave ${await picked()}`);
    await box.press("ArrowUp");
    await box.press("Tab");
    expect((await box.inputValue()).endsWith('"activity.sport_type": '), `Tab wrote ${await box.inputValue()}`);
    await menu().waitFor();
    expect(/"Run"|"Ride"/.test(await menu().textContent()), "no values offered after the field");
    await box.press("Escape");
    expect(!(await menu().count()), "Escape did not close the menu");
});

await step("query bar: operators inside a field's object, then Return runs the query", async () => {
    const box = filter();
    await box.fill("");
    await box.pressSequentially('{ "processing.attempts": { "$g', { delay: 30 });
    await menu().waitFor();
    const options = await menu().getByRole("option").allTextContents();
    expect(options.some((text) => text.includes("$gte")) && options.some((text) => text.includes("$gt")), `operators offered: ${options.join(", ")}`);
    await box.press("ArrowDown");
    await box.press("Enter");
    expect((await box.inputValue()).includes('"$gte": '), `Return wrote ${await box.inputValue()}`);
    await box.press("Escape");
    await box.pressSequentially("3 } }");
    await box.press("Enter");
    await page.getByText(/^259 documents$/).first().waitFor();
    // No index starts with processing.attempts: the plan says, in orange, that it reads every document.
    await page.getByText("Reads every document").first().waitFor();
});

await step("aggregation: three stages, each with its output and a preview", async () => {
    await page.getByRole("tab", { name: "Aggregation" }).click();
    for (const stage of ["$match", "$group", "$sort"]) await page.getByText(stage, { exact: true }).first().waitFor();
    const outs = await page.getByText(/^\d[\d,]* documents? out$/).allTextContents();
    expect(outs.length === 3, `stage outputs: ${outs.join(", ")}`);
    expect((await page.getByRole("article").count()) >= 7, "the stage previews are missing");
});

await step("indexes: each with its uses, the unused one in orange", async () => {
    await page.getByRole("tab", { name: "Indexes" }).click();
    const unused = page.getByText("object_id_1", { exact: true });
    await unused.waitFor();
    const color = await unused.evaluate((element) => getComputedStyle(element).color);
    expect(color === "rgb(242, 166, 90)", `object_id_1 is ${color}, not orange`);
    await page.getByText(/4,412 uses since 28 Oct/).waitFor();
    await page.getByRole("tab", { name: "Documents" }).click();
});

await step("Firestore: columns for the collection, the document and a sub-collection", async () => {
    await page.getByRole("navigation", { name: "Stores" }).getByRole("button", { name: /^clubs/ }).click();
    await page.getByText("Admin key").first().waitFor();
    for (const column of ["clubs", "paris-running-club", "members"]) await page.getByRole("region", { name: column }).waitFor();
    await page.getByRole("region", { name: "paris-running-club" }).getByRole("button", { name: /events/ }).click();
    await page.getByRole("region", { name: "events" }).waitFor();
    expect(!(await page.getByRole("region", { name: "members" }).count()), "members stayed open after events");
});

await step("DynamoDB: a query by partition key and sort key, then by the index", async () => {
    await page.getByRole("navigation", { name: "Stores" }).getByRole("button", { name: /fitfight-push-tokens/ }).click();
    await page.getByRole("combobox", { name: "Sort key condition" }).selectOption("any");
    const key = page.getByRole("textbox", { name: "user_id" });
    await key.fill("2c835484-f3e3-4224-ac1e-89af9ed02560");
    await page.getByRole("button", { name: "Query", exact: true }).click();
    await page.getByText(/^1 item, half a read unit/).waitFor();
    await page.getByRole("tab", { name: "Index by-token" }).click();
    await page.getByRole("textbox", { name: "token" }).fill("fb3174a48f928458ca98a7:APA91baafbec3af1fa4c5c9bd19858472db9fd");
    await page.getByRole("button", { name: "Query", exact: true }).click();
    await page.getByText(/^1 item, half a read unit/).waitFor();
});

await step("DynamoDB: the scan says what it reads first, then reads it", async () => {
    await page.getByRole("button", { name: "Scan", exact: true }).click();
    const sheet = page.getByRole("dialog", { name: "Scan reads all 2,914 items, about 148 read units" });
    await sheet.waitFor();
    await sheet.getByRole("button", { name: "Scan 2,914 items" }).click();
    await page.getByText(/^Scanned 2,914 items, 148 read units/).waitFor();
    await page.getByRole("button", { name: "Load more" }).first().click();
});

const landmarks = {
    "Tree and cards": () => page.getByRole("navigation", { name: "Stores" }),
    Workbench: () => page.getByRole("button", { name: /^Store:/ }),
    Columns: () => page.getByRole("region", { name: "Stores" }),
    "Query first": () => page.getByRole("complementary", { name: "Query" }),
    "Board and sheet": () => page.getByRole("button", { name: /^Open:/ }),
};
for (const [name, landmark] of Object.entries(landmarks)) {
    await step(`variant ${name}: opens on strava_webhooks_raw with its documents`, async () => {
        await pickVariant(name);
        await landmark().first().waitFor();
        await page.evaluate(() => {
            history.pushState(null, "", "?state=cards");
            dispatchEvent(new PopStateEvent("popstate"));
        });
        await page.getByText("strava_webhooks_raw").first().waitFor();
        await page.getByText(/259 documents/).first().waitFor();
    });
}

await step("variant Board and sheet: the sentence opens the query, a card opens a sheet", async () => {
    await page.getByRole("button", { name: /Where processing.status is "failed"/ }).click();
    await page.getByRole("dialog", { name: "Query" }).waitFor();
    await page.keyboard.press("Escape");
    await page.getByRole("article").first().getByRole("button").first().click();
    await page.getByRole("dialog", { name: /^Document/ }).waitFor();
    await page.keyboard.press("Escape");
});

await step("no page errors", async () => expect(!errors.length, [...new Set(errors)].slice(0, 5).join(" | ")));

await browser.close();
console.log(failed ? `\n${failed} failed` : "\nall passed");
process.exit(failed ? 1 : 0);
