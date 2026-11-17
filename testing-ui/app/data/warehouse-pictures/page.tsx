"use client";

import { Standalone } from "../../data-area/shell";
import * as page from "../../data-area/pages/warehouse-pictures";

// /data/warehouse-pictures: the page alone, with its picker. ?variant=<id>&state=<name> for screenshots, &bare without the picker.
export default function Route() {
    return <Standalone module={page} />;
}
