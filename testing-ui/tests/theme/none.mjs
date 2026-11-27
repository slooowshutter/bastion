// Proves the None theme: node tests/theme/none.mjs
// The Sidebar is a fixed column from the top of the window with Home, not a tab; the tools have no close; chats and
// terminals close; tabs still move; the center is one darker block; Home opens beside the Sidebar and a workspace closes
// it; ⌘B hides the Sidebar; the layout dragged in another theme comes back there. Exits with code 1 on any failure.
// The dev server must run on PORT (4318).

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const port = process.env.PORT ?? "4318";
const failures = [];
const check = (ok, what) => {
    console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
    if (!ok) failures.push(what);
};

const browser = await chromium.launch({ channel: "chrome" });
const page = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
page.on("pageerror", (error) => errors.push(error.message));
page.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text()));

const load = async (query) => {
    await page.goto(`http://localhost:${port}/${query}`, { waitUntil: "networkidle", timeout: 120000 });
    await page.waitForSelector(".dv-groupview");
    await page.waitForTimeout(800);
};
const left = (id) => page.evaluate((id) => document.querySelector(`[data-demo="tab-${id}"]`)?.getBoundingClientRect().left ?? null, id);
const hasClose = (id) => page.evaluate((id) => Boolean(document.querySelector(`[data-demo="tab-${id}"] .dock-close`)), id);
const sidebar = () => page.evaluate(() => Boolean(document.querySelector('[data-demo="fixed-sidebar"]')));

await load("?bare");
await page.evaluate(() => localStorage.clear());

// Another theme: the Sidebar is a tab, and the owner drags Changes to the far left.
await load("?bare&theme=cursor");
await page.evaluate(() => {
    const dock = window.__dock.api;
    dock.getPanel("changes").api.moveTo({ group: dock.getPanel("workspaces").group, position: "left" });
});
await page.waitForTimeout(300);
check((await left("changes")) < (await left("workspaces")), "Cursor: Changes dragged to the left of the Sidebar tab");

// None, from a link.
await load("?bare&theme=none");
check((await left("workspaces")) === null, "None: the Sidebar is not a tab");
const column = await page.evaluate(() => {
    const aside = document.querySelector('[data-demo="fixed-sidebar"]');
    return aside && { top: aside.getBoundingClientRect().top, home: [...aside.querySelectorAll("button")].some((button) => button.textContent.trim() === "Home"), list: Boolean(aside.querySelector('[data-demo="workspaces"]')) };
});
check(column?.top === 0 && column.home && column.list, "None: a Sidebar from the top of the window, with Home and the workspaces");
check((await left("changes")) > 900, "None: its own first layout, Changes on the right");
check((await page.evaluate(() => document.querySelector('[data-demo="tab-changes"]')?.closest(".dv-tab")?.getAttribute("draggable"))) === "true", "None: tabs still move");
for (const id of ["changes", "files", "checks", "search"]) check(!(await hasClose(id)), `None: ${id} has no close`);
const chat = await page.evaluate(() => document.querySelector('[data-demo^="tab-chat:"]')?.dataset.demo.slice(4));
const terminal = await page.evaluate(() => document.querySelector('[data-demo^="tab-term:"]')?.dataset.demo.slice(4));
for (const id of [chat, terminal]) check(await hasClose(id), `None: ${id} closes`);
const colors = await page.evaluate((chat) => {
    const color = (element) => element && getComputedStyle(element).backgroundColor;
    const group = (id) => document.querySelector(`[data-demo="tab-${id}"]`)?.closest(".dv-groupview");
    return {
        bar: color(group(chat).querySelector(".dv-tabs-and-actions-container")),
        center: color(group(chat).querySelector(".dv-content-container")),
        tools: color(group("changes").querySelector(".dv-content-container")),
        sidebar: color(document.querySelector('[data-demo="fixed-sidebar"]')),
    };
}, chat);
check(colors.bar === colors.center && colors.center !== colors.tools && colors.tools === colors.sidebar, `None: the center is one darker block (${JSON.stringify(colors)})`);

// Home opens beside the Sidebar; a workspace closes it.
await page.locator('[data-demo="fixed-sidebar"] button', { hasText: /^Home$/ }).click();
await page.waitForTimeout(500);
const home = await page.evaluate(() => document.querySelector('[data-demo="home"]')?.getBoundingClientRect().left ?? null);
check(home !== null && home >= 272, "None: Home opens beside the Sidebar");
await page.locator('[data-demo="fixed-sidebar"] [data-demo^="ws-"]').first().click();
await page.waitForTimeout(400);
check(!(await page.evaluate(() => Boolean(document.querySelector('[data-demo="home"]')))), "None: a workspace closes Home");

// ⌘B.
await page.keyboard.press("Meta+b");
await page.waitForTimeout(200);
check(!(await sidebar()), "None: ⌘B hides the Sidebar");
await page.keyboard.press("Meta+b");
await page.waitForTimeout(200);
check(await sidebar(), "None: ⌘B shows it again");

// Back to the other theme: its own layout, untouched.
await load("?bare&theme=cursor");
check((await left("changes")) < (await left("workspaces")), "Cursor again: the layout dragged there came back");
check(!(await sidebar()), "Cursor again: no fixed Sidebar");

check(errors.length === 0, `no page errors${errors.length ? `: ${errors.slice(0, 3).join(" | ")}` : ""}`);
await browser.close();
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
