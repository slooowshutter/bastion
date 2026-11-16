// Proves the Redis server page works: memory against its limit and what Redis drops when full, the hit rate, the
// clients, the keys of each database, the slow log, "Find big keys" with the memory of each prefix (with Stop), Pub/Sub
// messages arriving live, MONITOR refused on the Remote Upstash and running on the Local Valkey, the console with the
// help of each command as you type, and all five variants.
//   node tests/data/redis-server.mjs        (the dev server runs on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/redis-server`;
const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
tab.setDefaultTimeout(30_000);
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.location()?.url?.includes("favicon") && errors.push(message.text()));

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
const see = (text, options) => tab.getByText(text, options).first().waitFor({ state: "visible" });
// The dev server can be slow while other pages compile: wait for the page itself, not for the network to rest.
async function open(query) {
    await tab.goto(`${base}?${query}&bare`, { waitUntil: "domcontentloaded", timeout: 240_000 });
    await tab.locator('[aria-label^="Connection:"]').first().waitFor({ timeout: 240_000 });
}

await open("variant=a");

await step("memory against its limit, and what Redis drops when full", async () => {
    await see("212 MB");
    await see("of 256 MB");
    await see("83 percent full");
    await see("allkeys-lru", { exact: true });
    await see("When memory is full, Redis drops the keys used least recently, of any kind, lifetime or not.");
});

await step("hit rate, clients, keys per database", async () => {
    await see("94.2 percent");
    await see("38 connected of 1,000. 4 blocked, waiting for a job.");
    await see("1,204,000 keys");
    await see("48,210 keys");
    await see("76 percent with a lifetime");
});

await step("the slow log, and one entry opened", async () => {
    await see("48.2 ms");
    await tab.getByRole("button", { name: /ZREVRANGE leaderboard:fight:4c1e9b2a/ }).first().click();
    await see("Sent by");
});

await step("Find big keys walks, stops, goes on, and gives the memory by prefix", async () => {
    await tab.getByRole("button", { name: "Find big keys" }).click();
    await see(/Read [\d,]+ of 1,204,000 keys/);
    await tab.getByRole("button", { name: "Stop" }).click();
    await see(/Stopped\. Read [\d,]+ of 1,204,000 keys/);
    await tab.getByRole("button", { name: "Go on" }).click();
    await tab.getByText(/Read 1,204,000 keys in/).first().waitFor({ timeout: 60_000 });
    await see("61 percent");
    await see("events:activity");
    const rows = await tab.locator("ol > li").count();
    if (rows !== 50) throw new Error(`expected the 50 biggest keys, got ${rows}`);
});

await step("Pub/Sub: messages arrive live, and a new channel can be added", async () => {
    await tab.getByRole("tab", { name: /^Pub\/Sub/ }).click();
    const rows = tab.locator('[data-feed="pubsub"] li');
    const before = await rows.count();
    await tab.waitForTimeout(3_000);
    const after = await rows.count();
    if (after <= before) throw new Error(`no new message in 3 s (${before} then ${after})`);
    const field = tab.getByRole("textbox", { name: "Listen to a channel or a pattern" });
    await field.fill("bull:strava-sync:events");
    await field.press("Enter");
    await tab.locator('[data-feed="pubsub"]').getByText("bull:strava-sync:events").first().waitFor({ timeout: 15_000 });
});

await step("MONITOR is refused on the Remote Upstash, with its reason", async () => {
    await tab.getByRole("tab", { name: /^MONITOR/ }).click();
    await see("MONITOR runs on Local only");
    await see(/slows the server a lot/);
});

await step("MONITOR runs on the Local redis once it is started", async () => {
    await tab.getByRole("button", { name: "Open the Local redis" }).click();
    await see("redis is not running");
    await tab.getByRole("button", { name: "Start", exact: true }).click();
    await see("Valkey 8.1.1", { exact: false });
    await tab.getByRole("tab", { name: /^MONITOR/ }).click();
    await tab.getByRole("button", { name: "Start MONITOR" }).click();
    const lines = tab.locator('[data-feed="monitor"] > div');
    await lines.first().waitFor();
    const before = await lines.count();
    await tab.waitForTimeout(1_000);
    const after = await lines.count();
    if (after <= before) throw new Error(`MONITOR did not move (${before} then ${after})`);
    await see(/commands a second/);
});

await step("the console: completion, the help as you type, an answer, a refusal, and the ask before KEYS", async () => {
    await tab.getByRole("button", { name: /^Connection: redis/ }).click();
    await tab.getByRole("menuitemradio", { name: /Upstash Redis/ }).click();
    await tab.getByRole("tab", { name: /^Console/ }).click();
    const input = tab.getByRole("textbox", { name: "Command for Upstash Redis" });
    await input.click();
    await input.pressSequentially("ZRA");
    const menu = tab.getByRole("listbox", { name: "Suggestions" });
    await menu.waitFor();
    await menu.getByRole("option", { name: /ZRANGE/ }).first().waitFor();
    await input.press("ArrowDown");
    await input.press("ArrowUp");
    await input.press("Tab");
    if ((await input.inputValue()) !== "ZRANGE ") throw new Error(`Tab gave "${await input.inputValue()}"`);
    await see("Returns members in a sorted set within a range of indexes.");
    await input.pressSequentially("leaderboard:fight:9a03f1c2 0 ");
    await input.press("Escape");
    await input.pressSequentially("4 REV WITHSCORES");
    await input.press("Enter");
    await tab.getByText(/^1\d{5}$/).first().waitFor();
    await input.pressSequentially("SET flags maintenance");
    await input.press("Escape");
    await input.press("Enter");
    await see("Not sent.");
    await see(/SET writes, and Upstash Redis is read only/);
    await input.pressSequentially("KEYS session:*");
    await input.press("Escape");
    await input.press("Enter");
    await tab.getByRole("dialog", { name: "Run KEYS session:*?" }).waitFor();
    await tab.getByRole("button", { name: "Run SCAN instead" }).click();
    await see("SCAN 0 MATCH session:* COUNT 1000");
});

const words = { a: "Drawer", b: "Sidebar", c: "Wall", d: "Console first", e: "Memory map" };
for (const variant of ["a", "b", "c", "d", "e"]) {
    await step(`variant ${variant} (${words[variant]}) opens with the server`, async () => {
        await open(`variant=${variant}`);
        await see("Upstash Redis");
        await see("212 MB");
        await see("94.2 percent");
        if (variant === "e") await see("Find big keys");
    });
}

await step("variant e: the memory map fills as the walk reads", async () => {
    await open("variant=e&state=bigkeys");
    await tab.getByRole("button", { name: /^session:: / }).click();
    await see("Biggest keys of session:");
});

await browser.close();
const unique = [...new Set(errors)].filter((text) => !/Failed to load resource/.test(text));
if (unique.length) {
    failed++;
    console.log(`FAIL  page errors:\n      ${unique.slice(0, 10).join("\n      ")}`);
}
console.log(failed ? `\n${failed} failed` : "\nall passed");
process.exit(failed ? 1 : 0);
