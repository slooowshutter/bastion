"use client";

// S3 bucket (12.5): buckets, folders that open one level at a time, pages of 1,000 keys, the honest sort, search by
// prefix, "Get info" with a running count, versions, archived files, uploads in parts, links, moves, deletes, the
// bucket panel, and the wrong content type in orange. Five variants over one state (use-bucket.ts).

import { useEffect, useState } from "react";
import type { PageMeta, PageProps } from "../../shell";
import { bucketStates, useBucket } from "./use-bucket";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "bucket",
    title: "Bucket",
    connection: "r2-media",
    variants: [
        { id: "a", name: "Columns", note: "Each folder opens in a new column, one level at a time, as in Finder; the file's headers are the last column." },
        { id: "b", name: "Workbench", note: "A dense grid between the bucket tree and an inspector that never closes, for working through thousands of keys." },
        { id: "c", name: "Reading", note: "A calm list under a breadcrumb, actions only on hover, and a file opens as a sheet with its picture and headers." },
        { id: "d", name: "Two panes", note: "Two folders side by side, as in Transmit: a move is a drag from one pane to the other, details sit in a drawer." },
        { id: "e", name: "Address", note: "The key is the address: type a path to list by prefix, rows open in place, and long jobs run in a column of their own." },
    ],
    states: bucketStates,
};

/** The page follows `?state=` when the window goes back or forward, so each state is a place in the history. */
export function Page({ variant, state }: PageProps) {
    const [shown, setShown] = useState(state);
    useEffect(() => {
        const follow = () => {
            if (window.location.pathname === "/data/bucket") setShown(new URLSearchParams(window.location.search).get("state"));
        };
        window.addEventListener("popstate", follow);
        return () => window.removeEventListener("popstate", follow);
    }, []);
    return <Bucket key={shown ?? "start"} variant={variant} state={shown} />;
}

function Bucket({ variant, state }: PageProps) {
    const api = useBucket(state);
    switch (variant) {
        case "b":
            return <VariantB api={api} />;
        case "c":
            return <VariantC api={api} state={state} />;
        case "d":
            return <VariantD api={api} state={state} />;
        case "e":
            return <VariantE api={api} state={state} />;
        default:
            return <VariantA api={api} />;
    }
}
