// Proves Redis keys works: the tree split on ":" grows while the walk runs ("Read 40,000 of 1,204,000 keys"), the
// filter by pattern and by type, a key of each type opens with its view (a string with "View as", a hash, a list, a set,
// a sorted set, a stream with its consumer groups, JSON), lifetimes count down, an edit waits for cmd-S and is sent,
// "Delete all matching" shows its count before it deletes, and the five variants flip with the picker.
// Exits with 1 on any failure or page error.
//   node tests/data/redis-keys.mjs

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/redis-keys`;
const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
page.setDefaultTimeout(30_000);
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = (ok, what) => {
    if (!ok) failures.push(what);
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
};
const seen = (locator, timeout = 15_000) => locator.first().waitFor({ timeout }).then(() => true, () => false);
const walk = () => page.locator("[data-walk]").first().innerText();
const readCount = (text) => Number((text.match(/Read (?:all )?([\d,]+)/)?.[1] ?? "0").replace(/,/g, ""));

/** The busy dev server sometimes aborts a navigation: try again. */
async function open(url) {
    for (let attempt = 0; ; attempt++) {
        try {
            await page.goto(url, { waitUntil: "domcontentloaded", timeout: 240_000 });
            await page.locator("[data-walk]").first().waitFor({ timeout: 240_000 });
            return;
        } catch (error) {
            if (attempt === 2) throw error;
        }
    }
}

/** Variant A: filter on the key's own name, open the folders that hold it, click it. */
async function openKey(name) {
    await page.locator("input[data-filter]").fill(name);
    for (let i = 0; i < 6 && !(await page.locator(`[data-key="${name}"]`).count()); i++) {
        const closed = page.locator('[data-folder][aria-expanded="false"]');
        if (!(await closed.count())) break;
        await closed.first().click();
    }
    await page.locator(`[data-key="${name}"]`).click();
}

// 1. The walk builds the tree as it reads ------------------------------------------------------------------------------

await open(`${base}?variant=a`);
const samples = [];
const folderCounts = [];
for (let i = 0; i < 80; i++) {
    samples.push(readCount(await walk()));
    const session = page.locator('[data-folder="session:"]');
    if (await session.count()) folderCounts.push(Number((await session.innerText()).replace(/\D/g, "")));
    if (samples.at(-1) >= 40_000) break;
    await page.waitForTimeout(120);
}
check(await seen(page.locator("[data-walk]").filter({ hasText: "Read 40,000 of 1,204,000 keys" }), 60_000), 'the walk stops at "Read 40,000 of 1,204,000 keys"');
const grew = (list) => list.some((value, i) => i > 0 && value > list[i - 1]);
if (!grew(samples)) {
    // The page may have read its first stretch before we looked: watch "Read more" grow it instead.
    await page.getByRole("button", { name: "Read more" }).click();
    for (let i = 0; i < 40; i++) {
        samples.push(readCount(await walk()));
        folderCounts.push(Number((await page.locator('[data-folder="session:"]').innerText()).replace(/\D/g, "")));
        if (samples.at(-1) >= 80_000) break;
        await page.waitForTimeout(120);
    }
}
check(grew(samples), `the count of keys read grows while the walk runs (${[...new Set(samples)].slice(0, 6).join(", ")} ...)`);
check(grew(folderCounts), `the folder session grows with it (${[...new Set(folderCounts)].slice(0, 4).join(", ")} ...)`);
check(!(await page.locator("[data-walk]").first().innerText()).includes("KEYS"), "the walk never sends KEYS *");

// 2. Filter by pattern and by type ---------------------------------------------------------------------------------------

await page.locator("input[data-filter]").fill("cache:fight:*");
check(await seen(page.locator("[data-walk]").filter({ hasText: "match" })), "a pattern says how many keys of the walk match");
const folders = await page.locator("[data-folder]").evaluateAll((rows) => rows.map((row) => row.getAttribute("data-folder")));
check(folders.length > 0 && folders.every((path) => path.startsWith("cache:")), `the tree keeps only cache:fight:* (${folders.slice(0, 3).join(", ")})`);
await page.locator("input[data-filter]").fill("");
await page.getByRole("button", { name: "Filter by type" }).click();
await page.getByRole("menuitem", { name: "Sorted set" }).click();
const zsetFolders = await page.locator("[data-folder]").evaluateAll((rows) => rows.map((row) => row.getAttribute("data-folder")));
check(zsetFolders.length > 0 && zsetFolders.every((path) => path.startsWith("leaderboard:") || path.startsWith("bull:")), `the type menu keeps sorted sets only (${zsetFolders.join(", ")})`);
await page.getByRole("button", { name: "Filter by type" }).click();
await page.getByRole("menuitem", { name: "All types" }).click();

// 3. A key of each type opens with its view --------------------------------------------------------------------------------

const types = [
    ["session:8f2c1a7e09b44d1c", "hash"],
    ["notify:outbox", "list"],
    ["strava:dedupe:2026-11-15", "set"],
    ["leaderboard:fight:9a03f1c2", "zset"],
    ["events:activity", "stream"],
    ["cache:fight:9a03f1c2:standings", "json"],
    ["cache:fight:9a03f1c2:summary.gz", "string"],
];
for (const [name, view] of types) {
    await openKey(name);
    check(await seen(page.locator(`[data-view="${view}"]`)), `${name} opens as a ${view}`);
}
await page.getByRole("button", { name: "View as" }).click();
await page.getByRole("menuitem", { name: "gzip" }).click();
check(await seen(page.locator('[data-view="decoded"]').filter({ hasText: "gapSteps" })), 'the gzip string opens with "View as gzip"');
await openKey("events:activity");
check(await seen(page.locator('[data-group="standings-updater"]').filter({ hasText: "12,904" })), "the stream shows its consumer group that lags, 12,904 entries behind");

// 4. Lifetimes count down ----------------------------------------------------------------------------------------------------

await openKey("ratelimit:strava:app:15min");
const before = await page.locator("[data-lifetime]").first().innerText();
await page.waitForTimeout(2300);
const after = await page.locator("[data-lifetime]").first().innerText();
check(before.startsWith("Expires in") && before !== after, `the lifetime counts down (${before}, then ${after})`);

// 5. An edit waits for cmd-S, shows its command, and is sent ----------------------------------------------------------------

await page.getByRole("switch", { name: "Edits" }).click();
await openKey("session:8f2c1a7e09b44d1c");
await page.locator('[data-view="hash"] [role="row"]').filter({ hasText: "device" }).getByRole("button").first().click();
await page.getByLabel("Value of device").fill("iPhone17,1");
await page.getByLabel("Value of device").press("Enter");
check(await seen(page.locator("[data-pending]").filter({ hasText: "1 change waits" })), "the changed field waits for cmd-S");
await page.getByRole("button", { name: "Review 1 change" }).click();
check(await seen(page.getByRole("dialog", { name: "Review 1 change" }).filter({ hasText: "HSET session:8f2c1a7e09b44d1c device iPhone17,1" })), "the review shows the exact command");
await page.keyboard.press("Meta+s");
check(await seen(page.getByRole("status").filter({ hasText: "Sent 1 change" })), "cmd-S sends it");
check(await seen(page.locator('[data-view="hash"]').filter({ hasText: "iPhone17,1" })), "the hash shows the new value");

// 6. Delete all matching: the count first, then the deletes ------------------------------------------------------------------

await page.locator("input[data-filter]").fill("cache:fight:*");
await page.getByRole("button", { name: "More" }).click();
await page.getByRole("menuitem", { name: "Delete all matching" }).click();
check(await seen(page.getByRole("dialog", { name: "Counting the keys to delete" }), 5_000), "Delete all matching counts first, deleting nothing yet");
const ask = page.getByRole("dialog", { name: /^Delete [\d,]+ keys matching cache:fight:\*\?$/ });
check(await seen(ask, 180_000), `then asks with the count: "${await ask.getAttribute("aria-label").catch(() => "")}"`);
await page.locator("[data-confirm-delete]").click();
check(await seen(page.getByRole("status").filter({ hasText: /Deleted [\d,]+ keys matching cache:fight:\*/ }), 60_000), "the keys are deleted in batches, and it says so");
check(await seen(page.locator("[data-walk]").filter({ hasText: ", 0 match" })), "no key matching cache:fight:* is left in the tree");
await page.locator("input[data-filter]").fill("");

// 7. The five variants, flipped with the picker, keep the open key --------------------------------------------------------------

await openKey("leaderboard:fight:9a03f1c2");
await page.locator("input[data-filter]").fill("");
for (const variant of ["b", "c", "d", "e", "a"]) {
    await page.getByRole("button", { name: "Next design" }).click();
    const drawn = (await seen(page.locator("[data-walk]"))) && (await seen(page.locator('[data-view="zset"]')));
    check(drawn, `variant ${variant}: the walk line and the open sorted set`);
}

await browser.close();
if (errors.length) {
    console.log(`\npage errors:\n  ${[...new Set(errors)].join("\n  ")}`);
    failures.push("page errors");
}
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
