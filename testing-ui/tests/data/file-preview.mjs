// Proves the file preview works: an image, a video, a PDF, JSON, a CSV and a Parquet file as a grid, text, a base64
// image from a cell, "Showing the first 4 MB" of a big file, moving between files, and all five variants.
// One load, then the page's own controls and the picker: the page is opened once and driven like a person would.
//   node tests/data/file-preview.mjs        (the dev server on port 55000)

import { chromium } from "/Users/marclamy/.local/share/pw/node_modules/playwright/index.mjs";

const port = process.env.PORT ?? "55000";
const browser = await chromium.launch({ channel: "chrome" });
const tab = await browser.newPage({ viewport: { width: 1512, height: 945 } });
const errors = [];
const failures = [];
tab.on("pageerror", (error) => errors.push(error.message));
tab.on("console", (message) => message.type() === "error" && !message.text().includes("404") && errors.push(message.text().slice(0, 300)));

const check = async (name, test) => {
    try {
        const ok = await test();
        if (ok === false) throw new Error("the check returned false");
        console.log(`ok    ${name}`);
    } catch (error) {
        failures.push(name);
        console.log(`FAIL  ${name}: ${String(error.message ?? error).split("\n")[0]}`);
    }
};
const seen = (selector, timeout = 15_000) => tab.locator(selector).first().waitFor({ state: "visible", timeout });
const text = (value, timeout = 15_000) => tab.getByText(value, { exact: false }).first().waitFor({ state: "visible", timeout });
const next = async () => {
    await tab.evaluate(() => document.activeElement instanceof HTMLElement && document.activeElement.blur());
    await tab.keyboard.press("ArrowRight");
    await tab.waitForTimeout(400);
};
const pick = async (name) => {
    await tab.click('[aria-haspopup="listbox"]');
    await tab.click(`[role="option"]:has-text("${name}")`);
    await tab.evaluate(() => document.activeElement instanceof HTMLElement && document.activeElement.blur());
    await tab.waitForTimeout(800);
};

await tab.goto(`http://localhost:${port}/data/file-preview`, { waitUntil: "commit", timeout: 900_000 });
await tab.waitForSelector('[aria-label="Next design"]', { timeout: 900_000 });
await pick("Filmstrip");

// A, Filmstrip: every kind of file, moving with the arrow keys from the PDF.
await check("a PDF: three pages, its text can be found", async () => {
    await seen('img[alt="Page 1 of 3"]');
    await text("Page 1 of 3");
    await tab.keyboard.press("Meta+f");
    await tab.getByLabel("Find in the file").fill("marc");
    await text(" of ");
    return (await tab.locator('span.mix-blend-multiply').count()) > 0;
});
await tab.keyboard.press("Escape");

await next();
await check("JSON: colored source that folds", async () => {
    await text('"standings"');
    const fold = tab.locator('button[aria-label^="Fold lines"]').first();
    await fold.click({ force: true });
    await text(" lines");
    return true;
});

await next();
await check("a CSV as a grid, filtered, then its source", async () => {
    await seen('[role="grid"]');
    await seen('[role="columnheader"]:has-text("steps")');
    await tab.keyboard.press("Meta+f");
    await tab.locator('button[aria-haspopup="menu"]:has-text("user_id")').click();
    await tab.locator('[role="menuitem"]:has-text("steps")').click();
    await tab.locator('button[aria-haspopup="menu"]:has-text("contains")').click();
    await tab.locator('[role="menuitem"]:text-is(">")').click();
    await tab.getByLabel("Value").fill("15000");
    const count = await tab.getByText(/\d+ of 120 rows$/).first().textContent();
    if (!count || Number(count.split(" ")[0]) >= 120) throw new Error(`the filter kept ${count}`);
    await tab.getByRole("button", { name: "Clear" }).click();
    await tab.getByRole("tab", { name: "Source" }).click();
    await text("user_id,day,steps");
    await tab.getByRole("tab", { name: "Preview" }).click();
    return true;
});

await next();
await check("a Parquet file as a grid, and its schema", async () => {
    await seen('[role="columnheader"]:has-text("distance_m")');
    await seen('[role="columnheader"]:has-text("DOUBLE")');
    await tab.getByRole("tab", { name: "Schema" }).click();
    await text("Stored as");
    await tab.getByRole("tab", { name: "Rows" }).click();
    return true;
});

await next();
await check("text, wrapped", async () => {
    await text("Nightly jobs write here at 03:00 Paris time.");
    return (await tab.getByRole("button", { name: /Wrap lines: on/ }).count()) === 1;
});

await next();
await check("a base64 image from a cell, then its stored text", async () => {
    const image = tab.locator('img[src^="data:image/png;base64,"]').first();
    await image.waitFor({ state: "visible", timeout: 15_000 });
    const size = await image.evaluate((element) => [element.naturalWidth, element.naturalHeight]);
    if (size[0] !== 72 || size[1] !== 48) throw new Error(`decoded to ${size}`);
    await text("base64");
    await tab.getByRole("tab", { name: "Source" }).click();
    await text("data:image/png;base64,iVBOR");
    await tab.getByRole("tab", { name: "Preview" }).click();
    return true;
});

await next();
await check('a big file: "Showing the first 4 MB", then the next 4 MB', async () => {
    await text("Showing the first 4 MB of 1.7 GB");
    await tab.locator('[aria-label="The file\'s text"]').evaluate((element) => (element.scrollTop = element.scrollHeight));
    await text("The first 4 MB end here");
    await tab.getByRole("button", { name: "Read the next 4 MB" }).last().click();
    await text("Showing the first 8 MB of 1.7 GB");
    return true;
});

await next();
await check("an image, fitted, then at its actual size", async () => {
    const image = tab.locator('img[alt="a3f9e1c2.png"]');
    await image.waitFor({ state: "visible", timeout: 15_000 });
    if ((await image.evaluate((element) => element.naturalWidth)) !== 640) throw new Error("the image did not load");
    await tab.getByRole("button", { name: /^Zoom:/ }).click();
    await tab.locator('[role="menuitem"]:has-text("Actual size")').click();
    await seen('button[aria-label="Zoom: 100%"]');
    return true;
});

await next();
await check("a video that plays", async () => {
    const video = tab.locator("video[aria-label]").first();
    await video.waitFor({ state: "visible", timeout: 15_000 });
    await tab.waitForFunction(() => (document.querySelector("video[aria-label]")?.readyState ?? 0) >= 2, null, { timeout: 30_000 });
    await tab.getByRole("button", { name: "Play" }).click();
    await tab.waitForFunction(() => (document.querySelector("video[aria-label]")?.currentTime ?? 0) > 0.2, null, { timeout: 15_000 });
    await tab.getByRole("button", { name: "Pause" }).click();
    return true;
});

await check("moving between files: the strip and the keys", async () => {
    await tab.locator('[role="tab"][aria-label^="README.txt"]').click();
    await text("FitFight exports");
    await tab.keyboard.press("ArrowLeft");
    await seen('[role="tab"][aria-current="true"][aria-label^="daily-totals-2026-11-14.parquet"]');
    return true;
});

// The other four variants: each opens on the PDF, shows its own frame, and moves.
await pick("Desk");
await check("Desk: files by store, the headers beside the file", async () => {
    await seen('nav[aria-label="Files"] button[aria-current="true"]:has-text("standings-report-2026-10.pdf")');
    await seen('aside[aria-label="Headers"]');
    await tab.locator('nav[aria-label="Files"] button:has-text("README.txt")').click();
    await text("Nightly jobs write here");
    return true;
});

await pick("Tabs");
await check("Tabs: a tab per file, closing one moves to the next", async () => {
    await seen('[role="tablist"][aria-label="Open files"]');
    await tab.locator('[role="tab"]:has-text("standings-report-2026-10.json")').click();
    await text('"standings"');
    await tab.getByRole("button", { name: "Close standings-report-2026-10.json" }).click();
    await seen('[role="tab"][aria-selected="true"]:has-text("daily-totals-2026-11-14.csv")');
    return true;
});

await pick("Quick Look");
await check("Quick Look: Space puts the panel away and brings it back, the keys move", async () => {
    await seen('[role="region"][aria-label^="Preview of"]');
    await tab.keyboard.press("Space");
    await tab.locator('[role="region"][aria-label^="Preview of"]').waitFor({ state: "detached", timeout: 10_000 });
    await tab.keyboard.press("ArrowDown");
    await seen('[role="option"][aria-selected="true"]:has-text("standings-report-2026-10.json")');
    await tab.keyboard.press("Space");
    await seen('[role="region"][aria-label="Preview of standings-report-2026-10.json"]');
    return true;
});
await tab.keyboard.press("Escape");

await pick("Stage");
await check("Stage: the dots move between files", async () => {
    await seen('nav[aria-label="Files"] button[aria-current="true"]');
    await tab.locator('nav[aria-label="Files"] button[aria-label^="a3f9e1c2.png"]').click();
    await seen('img[alt="a3f9e1c2.png"]');
    return true;
});

await check("no page errors", async () => {
    if (errors.length) throw new Error([...new Set(errors)].slice(0, 5).join(" | "));
    return true;
});

await browser.close();
console.log(failures.length ? `\n${failures.length} failed` : "\nall passed");
process.exit(failures.length ? 1 : 0);
