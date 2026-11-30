// Proves the Needs you page of the Dashboard: node tests/dashboard/needs-you.mjs [--theme clay] [--shots]
// The approval of Standings tie-break comes first, the filter by kind filters, Allow lowers the count of the page list
// and brings the page to test, Try again starts a failed agent, a test opens its page and takes Works or a note,
// a task is checked by the engine after Done, "Take every default" clears the folded group, Later sets an item aside,
// and Reopen brings back what was cleared.
// --shots also writes shots/dashboard/needs-you-<moment>[-<theme>].png. Exits with code 1 on any failure.
// The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const args = process.argv.slice(2);
const option = (name) => (args.includes(`--${name}`) ? args[args.indexOf(`--${name}`) + 1] : null);
const theme = option("theme");
const shots = args.includes("--shots");
const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const context = await browser.newContext({ deviceScaleFactor: 1, viewport: { width: 1512, height: 945 } });
if (theme) await context.addInitScript((id) => window.localStorage.setItem("bastion-themes.variant", id), theme);
const tab = await context.newPage();
const errors = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));
const shot = async (name) => {
    if (!shots) return;
    await tab.waitForTimeout(450);
    await tab.screenshot({ path: new URL(`../../shots/dashboard/needs-you-${name}${theme ? `-${theme}` : ""}.png`, import.meta.url).pathname });
};
const list = tab.locator('[data-demo="needs-you-list"]');
const front = tab.locator('[data-demo="needs-you-item"]');
const done = tab.locator('[data-demo="needs-you-done"]');
const row = (id) => list.locator(`[data-item="${id}"]`);
const ids = () => list.locator("[data-item]").evaluateAll((rows) => rows.map((item) => item.dataset.item));
const waiting = async () => (await tab.locator('[data-demo="dash-nav-needs-you"]').getAttribute("aria-label")) ?? "Needs you, 0 waiting";
const toast = async () => (await tab.locator("[role=status]").allInnerTexts()).join(" | ");
const settle = () => tab.waitForTimeout(500);

await tab.goto(`http://localhost:${port}/dashboard?page=needs-you&bare`, { waitUntil: "networkidle" });
await list.waitFor();
await tab.waitForTimeout(900);

// 1. The list: the approval of Standings tie-break first, and in front with its command.
check((await ids())[0] === "tie-break", "the approval of Standings tie-break is the first item");
check((await row("tie-break").innerText()).includes("Standings tie-break"), "its line names the workspace");
const asked = await front.innerText();
check(asked.includes("npm run dev -- --port 3000") && asked.includes("Home Mac"), "it is in front, with npm run dev -- --port 3000 on Home Mac");
check((await waiting()) === "Needs you, 3 waiting", "the page list counts 3");
check((await ids()).length === 8, "three agents, three tests and two tasks show, the defaults folded");
await shot("ask");

// 2. The filter by kind.
await tab.getByRole("radio", { name: /^Test/ }).click();
await settle();
check((await ids()).join() === "test-sizes,test-charts,test-scan", "Test shows the three tests, the oldest first");
await tab.getByRole("radio", { name: /^All/ }).click();
await settle();

// 3. Allow: the count goes down, the item is done, and the page it was for is there to test.
await front.getByRole("button", { name: "Allow once" }).click();
await settle();
check((await waiting()) === "Needs you, 2 waiting", "Allow lowers the count of the page list to 2");
check((await toast()).includes("Allowed on Home Mac: npm run dev -- --port 3000"), "a toast says what was allowed");
check(!(await ids()).includes("tie-break") && (await ids()).includes("test-tie"), "its line leaves, and the tied fight comes in to test");
check((await done.innerText()).includes("Allowed once, by you"), "Done today says who allowed it");
check((await front.innerText()).includes("The scw CLI was refused"), "the next item comes in front: the agent that failed");
await shot("failed");

// 4. An agent that failed: Try again.
await front.getByRole("option", { name: /Try again/ }).click();
await settle();
check((await waiting()) === "Needs you, 1 waiting", "Try again lowers the count to 1");
check((await toast()).includes("tries again"), "a toast says the agent tries again");

// 5. A test: the link to the exact page, then Works.
await row("test-charts").click();
await settle();
check((await front.innerText()).includes("localhost:4312/admin"), "a test shows the address of its page");
await shot("test");
await front.getByRole("button", { name: "Open /admin" }).click();
await settle();
check((await toast()).includes("Opened http://localhost:4312/admin"), "Open opens the page of the workspace's own app");
await front.getByRole("button", { name: "Works" }).click();
await settle();
check(!(await ids()).includes("test-charts") && (await done.innerText()).includes("Works, by you"), "Works clears the test");

// 6. A test that does not work: the note goes to the chat that built it.
await row("test-sizes").click();
await settle();
await front.getByRole("button", { name: /Start and open/ }).click();
await tab.waitForTimeout(1900);
check((await toast()).includes("The app runs on Home Mac"), "Start and open starts the app first");
await front.getByRole("button", { name: "Does not work" }).click();
await front.getByLabel("What is wrong?").fill("The 640 size is blurry.");
await shot("note");
await front.getByRole("button", { name: "Send the note" }).click();
await settle();
check((await toast()).includes("Sent to the chat Group image sizes") && (await done.innerText()).includes("Does not work: The 640 size is blurry."), "the note is sent to the chat that built it");

// 7. A task for the owner: Done, and the engine checks it.
await row("do-record").click();
await settle();
await shot("do");
await front.getByRole("button", { name: "Done" }).click();
await tab.waitForTimeout(1900);
check((await toast()).includes("Checked: The engine may record the screen of Home Mac"), "Done makes the engine check, and it says what it saw");
check(!(await ids()).includes("do-record"), "the task leaves the list");

// 8. Later sets an item aside, to the end of its group.
await row("test-scan").click();
await settle();
await front.getByRole("button", { name: "Later" }).click();
await settle();
check((await row("test-scan").innerText()).includes("Later") && (await ids()).indexOf("test-scan") > (await ids()).indexOf("test-tie"), "Later sets the item aside, after the others to test");

// 9. The defaults: folded, a choice between versions, and all taken at once.
await list.getByRole("button", { name: /Defaults that stand/ }).click();
await row("decide-design").click();
await settle();
check((await front.innerText()).includes("Riviera") && (await front.locator('[role="option"]').count()) === 3, "a choice between versions shows as pictures");
await shot("pick");
await list.getByRole("button", { name: "Take every default" }).click();
await settle();
check(!(await ids()).some((id) => id.startsWith("decide-")) && (await toast()).includes("Took the 4 defaults"), "Take every default clears the four");

// 10. Reopen brings back what was cleared.
const riviera = done.locator("li").filter({ hasText: "Look at Riviera" });
await riviera.hover();
await riviera.getByRole("button", { name: "Reopen" }).click();
await settle();
check((await ids()).includes("test-riviera") && (await front.innerText()).includes("/preview/v09"), "Reopen brings a cleared test back, in front");

check(errors.length === 0, `no page error${errors.length ? `: ${[...new Set(errors)].slice(0, 3).join(" / ")}` : ""}`);
await browser.close();
if (failures.length) {
    console.log(`\n${failures.length} failed`);
    process.exit(1);
}
console.log("\nall passed");
