import type { ComponentType } from "react";
import DarkModern from "./v00-dark-modern";
import Graphite from "./v01-graphite";
import GraphiteDock from "./v11-graphite-dock";
import Nocturne from "./v02-nocturne";
import Velvet from "./v03-velvet";
import Glasshouse from "./v04-glasshouse";
import Lagoon from "./v05-lagoon";
import Ember from "./v06-ember";
import Porcelain from "./v07-porcelain";
import Kinari from "./v08-kinari";
import Riviera from "./v09-riviera";
import Sorbet from "./v10-sorbet";

export type VariantEntry = { id: string; name: string; note: string; Component: ComponentType };

// One design per file. All of them show the same fake data and share the same state (../shared).
export const variants: VariantEntry[] = [
    { id: "v11", name: "Graphite Dock", note: "Graphite where every panel is a tab you can drag, split and move, as in VS Code.", Component: GraphiteDock },
    { id: "v01", name: "Graphite", note: "Soft neutral dark with one rounded sheet. Calm, in the spirit of Conductor.", Component: Graphite },
    { id: "v02", name: "Nocturne", note: "Cool, refined dark with an indigo tint and very fine detail.", Component: Nocturne },
    { id: "v03", name: "Velvet", note: "Aubergine and rose, with a serif voice. Warm and a little romantic.", Component: Velvet },
    { id: "v04", name: "Glasshouse", note: "Bottle green, mint and brass. A quiet botanical dark.", Component: Glasshouse },
    { id: "v05", name: "Lagoon", note: "Frosted glass cards floating on a slow gradient of color.", Component: Lagoon },
    { id: "v06", name: "Ember", note: "Warm charcoal and amber, with book typography.", Component: Ember },
    { id: "v07", name: "Porcelain", note: "Bright and airy, like a native Mac app made with great care.", Component: Porcelain },
    { id: "v08", name: "Kinari", note: "Japanese stationery: unbleached paper, indigo ink, one red stamp.", Component: Kinari },
    { id: "v09", name: "Riviera", note: "A Grand Prix poster from the sixties: sea blue, sand and coral.", Component: Riviera },
    { id: "v10", name: "Sorbet", note: "Playful pastels, round shapes and soft colored shadows.", Component: Sorbet },
    { id: "v00", name: "Dark Modern (before)", note: "The earlier square, grey design in VS Code's colors. Kept to compare.", Component: DarkModern },
];
