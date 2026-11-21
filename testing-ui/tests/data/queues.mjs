// Proves the Queues page works: the BullMQ queue strava-sync found by itself with its counts by state, the jobs of each
// state, a failed job with its error, stack, data and tries, "Send to agent" on it, the SQS dead letters (with the
// Production warning), the Kafka topic with the lag of each consumer as a line over the last hour, and all five variants.
//   node tests/data/queues.mjs        (the dev server must run on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const base = `http://localhost:${process.env.PORT ?? "55000"}/data/queues`;
const browser = await chromium.launch({ channel: "chrome" });
const tab = await (await browser.newContext({ viewport: { width: 1512, height: 945 } })).newPage();
tab.setDefaultTimeout(60_000);
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
const failures = [];
const check = async (name, run) => {
    try {
        await run();
        console.log(`ok    ${name}`);
    } catch (error) {
        failures.push(name);
        console.log(`FAIL  ${name}\n      ${String(error.message ?? error).split("\n")[0]}`);
    }
};
const open = async (query) => {
    await tab.goto(`${base}?${query}&bare`, { waitUntil: "domcontentloaded", timeout: 180_000 });
    await tab.getByRole("heading", { name: "Queues", level: 1 }).waitFor({ timeout: 180_000 });
};
const see = (text) => tab.getByText(text, { exact: false }).first().waitFor();
const details = () => tab.getByRole("complementary", { name: "Details" });
const list = () => tab.getByRole("region", { name: "Queue" });

await open("variant=a");

await check("strava-sync is found by itself, with its counts by state", async () => {
    await see("Found by itself in Upstash Redis");
    const states = tab.getByRole("tablist", { name: "States" });
    for (const [word, count] of [["Waiting", "1,284"], ["Active", "6"], ["Delayed", "212"], ["Completed", "98,421"], ["Failed", "37"]]) {
        await states.getByRole("tab", { name: new RegExp(`${word}\\s*${count}`) }).waitFor();
    }
});

await check("the jobs of each state", async () => {
    const states = tab.getByRole("tablist", { name: "States" });
    for (const [word, firstId] of [["Waiting", "185503"], ["Active", "184214"], ["Delayed", "184209"], ["Completed", "184212"], ["Failed", "184213"]]) {
        await states.getByRole("tab", { name: new RegExp(`^${word}`) }).click();
        await list().getByText(firstId, { exact: true }).first().waitFor();
    }
});

await check("a failed job shows its error, its stack, its data and its tries", async () => {
    await list().getByText("184213", { exact: true }).first().click();
    const panel = details();
    await panel.getByText("Cannot read properties of undefined (reading 'summary_polyline')").waitFor();
    await panel.getByRole("button", { name: /saveActivity/ }).waitFor();
    await panel.getByText('"private"').waitFor();
    await panel.getByText("Failed all 5 tries").waitFor();
    await panel.getByText("Try 5").waitFor();
});

await check('"Send to agent" on the failed job puts it in the chat', async () => {
    await details().getByRole("button", { name: "Send to agent" }).click();
    await tab.getByRole("status").filter({ hasText: "Added to the chat: strava-sync job 184213: failed" }).waitFor();
});

await check("the SQS queue shows its dead letters, and asks before Production data goes out", async () => {
    await tab.getByRole("navigation", { name: "Queues" }).getByRole("button", { name: /strava-webhooks-dlq/ }).click();
    await see("Each one was received 5 times from strava-webhooks");
    await list().getByText("Lambda timed out after 30.00 seconds").first().waitFor();
    await details().getByText("Last error").waitFor();
    await details().getByRole("button", { name: "Send to agent" }).click();
    const sheet = tab.getByRole("dialog", { name: "Send Production data to the agent?" });
    await sheet.waitFor();
    await sheet.getByRole("button", { name: "Send to Anthropic" }).click();
    await tab.getByRole("status").filter({ hasText: "dead letter" }).waitFor();
});

await check("the Kafka topic draws the lag of each consumer as a line over the last hour", async () => {
    await tab.getByRole("navigation", { name: "Queues" }).getByRole("button", { name: /activity-events/ }).click();
    const chart = list().locator('svg[role="img"]').first();
    await chart.waitFor();
    const label = await chart.getAttribute("aria-label");
    for (const group of ["standings-updater", "search-indexer", "analytics-sink"]) if (!label?.includes(group)) throw new Error(`the chart has no line for ${group}`);
    if ((await chart.locator("path[fill=none]").count()) !== 3) throw new Error("the chart should hold three lines");
    await see("Falls behind from");
    await chart.hover({ position: { x: 400, y: 80 } });
    await see("12,793 behind");
});

for (const variant of ["a", "b", "c", "d", "e"]) {
    await check(`variant ${variant} opens on the failed job and flips to Kafka`, async () => {
        await open(`variant=${variant}`);
        await see("summary_polyline");
        await open(`variant=${variant}&state=kafka`);
        await see("standings-updater");
    });
}

await browser.close();
if (errors.length) {
    failures.push("page errors");
    console.log(`page errors:\n${[...new Set(errors)].map((error) => `  ${error}`).join("\n")}`);
}
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
