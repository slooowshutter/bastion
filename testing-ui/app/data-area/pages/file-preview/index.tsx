"use client";

// File preview (section 16 inside the Data area): one viewer for every kind of file the Data tab opens, an S3 object or a
// database cell. An image, a video, a PDF, JSON, a CSV and a Parquet file as a grid, text, a base64 image from a cell,
// and the first 4 MB of a big file. Five variants of the same viewer and the same files.

import type { PageMeta, PageProps } from "../../shell";
import { states } from "./logic";
import { VariantA } from "./variant-a";
import { VariantB } from "./variant-b";
import { VariantC } from "./variant-c";
import { VariantD } from "./variant-d";
import { VariantE } from "./variant-e";

export const meta: PageMeta = {
    id: "file-preview",
    title: "File preview",
    connection: "s3-exports",
    variants: [
        { id: "a", name: "Filmstrip", note: "The file large in the middle, and a strip of every file's real picture under it to move by sight." },
        { id: "b", name: "Desk", note: "Everything at once for work: the files by store on the left, a dense view, every header of the object on the right." },
        { id: "c", name: "Tabs", note: "Each file a tab, as in the editor, with its path as a breadcrumb into the bucket and the headers behind Info." },
        { id: "d", name: "Quick Look", note: "The list stays the page: Space shows the file in a panel over it, and up and down move while it follows." },
        { id: "e", name: "Stage", note: "The file alone, edge to edge: its name stays in the corner, the bar and the arrows come up on hover." },
    ],
    states,
};

const variants = { a: VariantA, b: VariantB, c: VariantC, d: VariantD, e: VariantE } as const;

export function Page({ variant, state }: PageProps) {
    const View = variants[variant as keyof typeof variants] ?? VariantA;
    // A new variant or state starts the viewer fresh, on the file the state asks for.
    return <View key={`${variant}:${state ?? ""}`} state={state} />;
}
