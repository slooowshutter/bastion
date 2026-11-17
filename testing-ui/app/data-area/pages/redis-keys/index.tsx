"use client";

// Redis keys (12.6): the walk that builds the tree split on ":", the filter by pattern and by type, the view of each
// type, edits that wait for cmd-S, and "Delete all matching" with its count first. Five variants, one state.

import { useEffect, useState } from "react";
import { ProductionFrame } from "../../kit";
import type { PageMeta, PageProps } from "../../shell";
import { useRedisKeys } from "./controller";
import { Sheets } from "./parts";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "redis-keys",
    title: "Redis keys",
    connection: "redis-upstash",
    variants: [
        { id: "a", name: "Tree and panel", note: "The folders of the key names on the left with every fact on each row, the open key beside them." },
        { id: "b", name: "Breadcrumb and sheet", note: "One folder at a time under a breadcrumb, and a key opens in a sheet over the list, which stays where you left it." },
        { id: "c", name: "Working grid", note: "A dense grid of full key names to sort by type, lifetime or memory, the folders as a rail, the value docked below." },
        { id: "d", name: "Columns", note: "Each part of a name opens the next column, as in Finder, and the key opens in the last one." },
        { id: "e", name: "Outline", note: "A calm outline to read: folders show their share of the walk, a key opens in place, details wait for the pointer." },
    ],
    states: ["walking", "filter", "types", "type", "string", "view-as", "image", "text", "lifetime", "hash", "list", "set", "zset", "stream", "json", "edits-on", "edit", "edit-field", "review", "ttl", "rename", "counting", "delete", "deleting", "empty", "gone", "local"],
};

const variants = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

type Shot = { variant: string; state: string | null; key: number };

export function Page({ variant, state }: PageProps) {
    // Screenshots on a busy dev server: one load, then each variant and state asked by an event, without a reload.
    // window.dispatchEvent(new CustomEvent("redis-keys:shot", { detail: { variant: "b", state: "hash" } }))
    const [shot, setShot] = useState<Shot | null>(null);
    useEffect(() => {
        const onShot = (event: Event) => {
            const detail = (event as CustomEvent<{ variant?: string; state?: string | null }>).detail ?? {};
            setShot((now) => ({ variant: detail.variant ?? now?.variant ?? variant, state: detail.state === undefined ? (now ? now.state : state) : detail.state, key: (now?.key ?? 0) + 1 }));
        };
        window.addEventListener("redis-keys:shot", onShot);
        return () => window.removeEventListener("redis-keys:shot", onShot);
    }, [variant, state]);
    return <Keys key={shot?.key ?? 0} variant={shot?.variant ?? variant} state={shot ? shot.state : state} />;
}

function Keys({ variant, state }: PageProps) {
    const rk = useRedisKeys(state);
    const View = variants[variant as keyof typeof variants] ?? VariantA;
    return (
        <ProductionFrame on={rk.connection.tag === "production"}>
            <View rk={rk} />
            <Sheets rk={rk} />
        </ProductionFrame>
    );
}
