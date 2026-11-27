// This Mac's power, read from `pmset -g batt`, so the Machines page shows the real battery or charger of "This Mac".
// The dev server runs on the owner's Mac, so the Mac that answers is the one in front of them. Where `pmset` is
// missing (not a Mac), the route answers 503 and the page keeps its sample values.

import { execFile } from "node:child_process";
import { promisify } from "node:util";

export const dynamic = "force-dynamic";

const run = promisify(execFile);

export async function GET() {
    try {
        const { stdout } = await run("pmset", ["-g", "batt"], { timeout: 5_000 });
        // "Now drawing from 'Battery Power'" then " -InternalBattery-0 (id=…)\t72%; discharging; 4:12 remaining …".
        // A Mac without a battery prints only the first line.
        const level = /\t(\d+)%;\s*([^;]+)/.exec(stdout);
        const percent = level ? Number(level[1]) : null;
        if (stdout.includes("'Battery Power'") && percent !== null) return Response.json({ power: `On battery, ${percent}%`, battery: percent });
        const charging = level?.[2].trim() === "charging";
        return Response.json({ power: percent === null ? "Plugged in" : `Plugged in, ${percent}%${charging ? ", charging" : ""}`, battery: null });
    } catch (error) {
        console.error("pmset failed:", error);
        return Response.json({ error: error instanceof Error ? error.message : String(error) }, { status: 503 });
    }
}
