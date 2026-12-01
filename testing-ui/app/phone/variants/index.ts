// The designs of the phone app: five takes on the Drawer (Claude-style) design. Each file exports its `meta` and the
// design as its default. `base-drawer.tsx.txt` is the first Drawer design, kept as the shared starting point.
import D1, { meta as m1 } from "./d1-claude";
import D2, { meta as m2 } from "./d2-home";
import D3, { meta as m3 } from "./d3-stages";
import D4, { meta as m4 } from "./d4-rail";
import D5, { meta as m5 } from "./d5-command";

export type PhoneMeta = {
    id: string;
    name: string;
    /** The apps this design learns from. */
    inspiredBy: string;
    /** The idea, in two or three sentences. */
    idea: string;
    /** What to try on it, one gesture or tap per line. */
    tryThis: string[];
    /** The color behind the screen in light mode, and in dark mode. */
    light: string;
    dark: string;
};

export const designs: { meta: PhoneMeta; Design: () => React.ReactNode }[] = [
    { meta: m1, Design: D1 },
    { meta: m2, Design: D2 },
    { meta: m3, Design: D3 },
    { meta: m4, Design: D4 },
    { meta: m5, Design: D5 },
];
