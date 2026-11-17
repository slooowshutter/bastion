"use client";

// Redis server and live (12.6): the memory against its limit and what Redis drops when full, the hit rate, the clients,
// the keys of each database, the slow log, "Find big keys" with the memory of each prefix, Pub/Sub, MONITOR (Local only)
// and the console with the help of each command. Five variants of one page; the state is shared (model.tsx).

import type { PageMeta, PageProps } from "../../shell";
import { useRedisModel } from "./model";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "redis-server",
    title: "Redis server",
    connection: "redis-upstash",
    variants: [
        { id: "a", name: "Drawer", note: "The server reads as one calm page, top to bottom; Pub/Sub, MONITOR and the console rise from a drawer at the bottom, like the terminal." },
        { id: "b", name: "Sidebar", note: "A list of views at the left, each with its one live number, and one view at a time with the whole room." },
        { id: "c", name: "Wall", note: "Everything at once in a dense working grid, with the live feed streaming down the right edge." },
        { id: "d", name: "Console first", note: "The console is the page, with the help of each command as you type; the server's facts wait in a narrow inspector." },
        { id: "e", name: "Memory map", note: "The memory limit drawn as one box that the walk fills, prefix by prefix, with the rest of the server around it." },
    ],
    states: ["bigkeys-walking", "bigkeys", "pubsub", "slowlog", "monitor-refused", "monitor", "local-off", "console", "console-menu", "console-refused", "console-ask"],
};

const variants = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    const model = useRedisModel(state, variant);
    const View = variants[variant as keyof typeof variants] ?? VariantA;
    return <View model={model} />;
}
