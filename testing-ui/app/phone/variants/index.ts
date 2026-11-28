// The five designs of the phone app. Each file exports its `meta` and the design as its default.
import P1, { meta as m1 } from "./p1-inbox";
import P2, { meta as m2 } from "./p2-drawer";
import P3, { meta as m3 } from "./p3-deck";
import P4, { meta as m4 } from "./p4-threads";
import P5, { meta as m5 } from "./p5-sheet";

export type PhoneMeta = {
    id: string;
    name: string;
    /** The apps this design learns from. */
    inspiredBy: string;
    /** The idea, in two or three sentences. */
    idea: string;
    /** What to try on it, one gesture or tap per line. */
    tryThis: string[];
    /** The status bar's ink on this design's first screen. */
    tone?: "light" | "dark";
    /** The color behind the screen. */
    background?: string;
};

export const designs: { meta: PhoneMeta; Design: () => React.ReactNode }[] = [
    { meta: m1, Design: P1 },
    { meta: m2, Design: P2 },
    { meta: m3, Design: P3 },
    { meta: m4, Design: P4 },
    { meta: m5, Design: P5 },
];
