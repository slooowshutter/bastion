// Proves the S3 bucket page works (12.5): buckets, folders one level at a time, Load more, the honest sort, search by
// prefix and inside names, Get info with a running count and Stop, the versions switch, an archived file, uploads in
// parts and drag to upload, the signed link and the public link, a move with progress, a folder delete with its count
// first (and the typed name on Production), the bucket panel, the wrong type in orange, and all five variants.
//   node tests/data/bucket.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/bucket`;
const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ viewport: { width: 1512, height: 945 }, deviceScaleFactor: 1 });
const page = await context.newPage();
page.setDefaultTimeout(20_000);
page.setDefaultNavigationTimeout(240_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

const failures = [];
async function step(name, run) {
    try {
        await run();
        console.log(`ok    ${name}`);
    } catch (error) {
        failures.push(name);
        console.log(`FAIL  ${name}\n      ${String(error.message ?? error).split("\n")[0]}`);
    }
}
// The page loads once; each step then opens its state through the history (the page follows ?state= on popstate) and
// picks its variant with the picker, so the proof does not wait for the dev server between steps.
let loaded = false;
const setVariant = async (id) => {
    for (let i = 0; i < 6 && (await page.evaluate(() => localStorage.getItem("data.bucket.variant"))) !== id; i++) await page.getByRole("button", { name: "Next design" }).click();
};
const open = async (query) => {
    const params = new URLSearchParams(query);
    const state = params.get("state");
    if (!loaded) {
        await page.goto(`${base}?${query}`, { waitUntil: "domcontentloaded" });
        await page.getByRole("button", { name: "Next design" }).waitFor({ timeout: 300_000 });
        loaded = true;
    } else {
        // A rebuild of the shared dev server can reload the page: wait for it to come back.
        await page.getByRole("button", { name: "Next design" }).waitFor({ timeout: 300_000 });
        await page.keyboard.press("Escape");
        await setVariant(params.get("variant") ?? "a");
        await page.evaluate(() => {
            history.pushState({}, "", "/data/bucket?state=__none");
            window.dispatchEvent(new PopStateEvent("popstate"));
        });
        // A separate turn, so the page really leaves and comes back: each step starts fresh.
        await page.waitForTimeout(100);
        await page.evaluate((next) => {
            history.pushState({}, "", `/data/bucket${next ? `?state=${next}` : ""}`);
            window.dispatchEvent(new PopStateEvent("popstate"));
        }, state);
    }
    await page.getByText("Edits o", { exact: false }).first().waitFor();
};
const status = () => page.getByRole("status").filter({ hasNotText: "Added to the chat" });
const expectText = async (text, scope = page) => scope.getByText(text, { exact: false }).first().waitFor();
const turnOnEdits = async () => {
    await page.getByRole("button", { name: /Edits off/ }).click();
    await page.getByRole("dialog").getByRole("button", { name: "Turn on edits" }).click();
};

await step("buckets, under their connections", async () => {
    await open("variant=a&state=root");
    const nav = page.getByRole("navigation", { name: "Buckets" });
    for (const name of ["fitfight-media", "fitfight-uploads", "fitfight-exports"]) await expectText(name, nav);
    await nav.getByRole("button", { name: "fitfight-uploads", exact: true }).click();
    for (const name of ["incoming", "season-recap", "support"]) await expectText(name, page.getByRole("region", { name: /Keys of fitfight-uploads/ }));
});

await step("folders open one level at a time, then Load more", async () => {
    await open("variant=a&state=root");
    await page.getByRole("button", { name: "avatars", exact: true }).click();
    await page.getByRole("region", { name: "Keys of avatars/" }).waitFor();
    await expectText("First 1,000 keys", status());
    await status().getByRole("button", { name: "Load more" }).click();
    await expectText("First 2,000 keys", status());
    await status().getByRole("button", { name: "Load more" }).click();
    await page.getByText(/All 2,41\d files/).first().waitFor();
});

await step("the honest sort: Sorted 3,000 of more, then Load all", async () => {
    await open("variant=a&state=root");
    await page.getByRole("button", { name: "tmp", exact: true }).click();
    await page.getByRole("button", { name: "resize-cache", exact: true }).click();
    await status().getByRole("button", { name: "Load more" }).click();
    await expectText("First 2,000 keys", status());
    await status().getByRole("button", { name: "Load more" }).click();
    await expectText("First 3,000 keys", status());
    await page.getByRole("button", { name: /^Sort by/ }).click();
    await page.getByRole("menuitem", { name: /^Size/ }).click();
    await expectText("Sorted 3,000 of more", status());
    await status().getByRole("button", { name: "Load all" }).click();
    await page.getByText("Sorted all 12,408").first().waitFor({ timeout: 30_000 });
});

await step("search by prefix, then inside names", async () => {
    await open("variant=a");
    await page.getByRole("textbox", { name: "Find keys that start with" }).fill("a3");
    await expectText("7 keys start with avatars/a3, one request", status());
    await open("variant=c&state=root");
    await page.getByRole("textbox", { name: "Find keys that start with" }).fill("intro");
    await status().getByRole("button", { name: "Search inside names" }).click();
    await page.getByText(/Read all 15,08\d keys: 11 names contain intro/).waitFor({ timeout: 30_000 });
});

await step("Get info on a folder: a running count, Stop, then the full count", async () => {
    await open("variant=a&state=root");
    await page.getByRole("button", { name: "Get info on tmp/" }).click();
    const details = page.getByRole("complementary", { name: "Details" });
    await expectText("files so far", details);
    await details.getByRole("button", { name: "Stop" }).click();
    await expectText("files when stopped", details);
    await details.getByRole("button", { name: "Count again" }).click();
    await details.getByText("12,408").first().waitFor({ timeout: 30_000 });
    await expectText("files at 1 level", details);
});

await step("the versions switch shows old versions and delete markers", async () => {
    await open("variant=b");
    const tree = page.getByRole("navigation", { name: "Buckets and folders" });
    await tree.getByRole("button", { name: "fitfight-exports", exact: true }).click();
    for (const name of ["exports", "2026", "11"]) await tree.getByRole("button", { name, exact: true }).click();
    await expectText("18 deleted files keep their old versions", status());
    await page.getByRole("switch", { name: "Show versions" }).click();
    await page.getByText("Delete marker").first().waitFor();
    if (!(await page.locator("body").innerText()).includes("daily-totals-2026-11-03.csv")) throw new Error("The deleted file did not come back with its versions");
});

await step("an archived file: greyed, Archived, Restore with its time", async () => {
    await open("variant=b&state=archived");
    await expectText("Archived");
    await expectText("It cannot be read until it is restored, which takes 3 to 5 hours");
    await page.getByRole("complementary", { name: "Inspector" }).getByRole("button", { name: "Restore", exact: true }).click();
    await page.getByRole("dialog").getByRole("button", { name: "Turn on edits" }).click();
    await page.getByRole("dialog").getByRole("button", { name: /^Restore, 3 to 5 hours/ }).click();
    await expectText("Restoring with the standard speed");
});

await step("uploads in parts with progress, and drag to upload", async () => {
    await open("variant=a&state=uploads");
    const strip = page.getByRole("img", { name: /of 29 parts sent/ });
    const before = Number((await strip.getAttribute("aria-label")).split(" ")[0]);
    await expectText("Part 12 failed at 90 percent and is being sent again alone");
    await page.waitForTimeout(2_000);
    const after = Number((await strip.getAttribute("aria-label")).split(" ")[0]);
    if (!(after > before)) throw new Error(`The parts did not move: ${before} then ${after}`);
    const drop = await page.evaluateHandle(() => {
        const data = new DataTransfer();
        data.items.add(new File([new Uint8Array(180_000)], "finish-line.jpg", { type: "image/jpeg" }));
        return data;
    });
    const zone = page.locator('[data-drop="fitfight-uploads/season-recap/2026/"]');
    await zone.dispatchEvent("dragenter", { dataTransfer: drop });
    await expectText("Drop to upload to");
    await zone.dispatchEvent("drop", { dataTransfer: drop });
    await expectText("finish-line.jpg");
    await page.getByRole("region", { name: "Keys of season-recap/2026/" }).getByText("finish-line.jpg").waitFor({ timeout: 30_000 });
});

await step("the signed link with its lifetime, and the public link", async () => {
    await open("variant=c&state=link");
    const sheet = page.getByRole("dialog");
    await expectText("It stops working at", sheet);
    if ((await sheet.getByRole("tab", { name: "1 hour" }).getAttribute("aria-selected")) !== "true") throw new Error("1 hour is not the default");
    await sheet.getByRole("tab", { name: "7 days" }).click();
    await sheet.getByText(/in 7 days/).waitFor();
    if (!(await sheet.innerText()).includes("X-Amz-Expires=604800")) throw new Error("The link does not say 7 days");
    await expectText("https://media.fitfight.app/avatars/", sheet);
    await sheet.getByRole("button", { name: "Copy public link" }).waitFor();
});

await step("a folder move with progress", async () => {
    await open("variant=a&state=root");
    await turnOnEdits();
    await page.getByRole("button", { name: "Get info on tmp/" }).click();
    await page.getByRole("complementary", { name: "Details" }).getByRole("button", { name: "Move" }).click();
    const move = page.getByRole("button", { name: "Move 12,408 files" });
    await move.waitFor({ timeout: 30_000 });
    await move.click();
    await page.getByText(/Moving \d+ percent/).first().waitFor();
    await page.getByRole("button", { name: /1 running/ }).click();
    await expectText("each copied then deleted");
    await page.getByText("Moved 12,408 files to archive/tmp/").first().waitFor({ timeout: 40_000 });
    await expectText("archive");
});

await step("a folder delete: its count first, then progress", async () => {
    await open("variant=d&state=root");
    await turnOnEdits();
    const tmp = page.getByRole("region", { name: /Front pane/ }).locator("div.group").filter({ has: page.getByRole("button", { name: "tmp", exact: true }) });
    await tmp.hover();
    await tmp.getByRole("button", { name: "Get info" }).click();
    await page.getByRole("region", { name: "Drawer" }).getByRole("button", { name: "Delete" }).click();
    await page.getByRole("dialog", { name: "Delete everything under tmp/?" }).or(page.getByRole("dialog", { name: "Delete 12,408 files under tmp/?" })).waitFor();
    await page.getByRole("dialog", { name: "Delete 12,408 files under tmp/?" }).waitFor({ timeout: 30_000 });
    await page.getByRole("button", { name: "Delete 12,408 files" }).click();
    await page.getByText(/Deleting [\d,]+ of 12,408/).first().waitFor();
    await page.getByText("Deleted 12,408 files under tmp/").first().waitFor({ timeout: 30_000 });
});

await step("a delete on Production asks for the folder's name", async () => {
    await open("variant=e&state=delete-prod");
    const button = page.getByRole("dialog").getByRole("button", { name: /^Delete \d/ });
    if (await button.isEnabled()) throw new Error("Delete is enabled before the name is typed");
    await page.getByRole("textbox", { name: "Type exports/2026/09/ to confirm" }).fill("exports/2026/09/");
    if (!(await button.isEnabled())) throw new Error("Delete stays disabled after the name");
});

await step("the bucket panel: region, versions, public, CORS", async () => {
    await open("variant=a&state=bucket");
    const details = page.getByRole("complementary", { name: "Details" });
    for (const text of ["Region", "auto (Western Europe)", "Versions", "Public", "https://media.fitfight.app", "CORS", "https://*.fitfight.app", "GET"]) await expectText(text, details);
});

await step("the wrong content type in orange", async () => {
    await open("variant=b");
    const type = page.getByRole("complementary", { name: "Inspector" }).getByText("application/octet-stream", { exact: true });
    const color = await type.evaluate((element) => getComputedStyle(element).color);
    if (color !== "rgb(242, 166, 90)") throw new Error(`The type is ${color}, not orange`);
    await expectText("A browser downloads this file instead of showing it");
});

for (const variant of ["a", "b", "c", "d", "e"]) {
    await step(`variant ${variant}`, async () => {
        await open(`variant=${variant}`);
        await expectText("fitfight-media");
        await page.getByText("application/octet-stream").first().waitFor();
    });
}

await browser.close();
const unique = [...new Set(errors)];
if (unique.length) {
    console.log(`\npage errors (${unique.length}):`);
    for (const error of unique.slice(0, 12)) console.log(`  ${error}`);
}
if (failures.length || unique.length) {
    console.log(`\n${failures.length} failed${unique.length ? `, ${unique.length} page errors` : ""}`);
    process.exit(1);
}
console.log("\nall passed");
