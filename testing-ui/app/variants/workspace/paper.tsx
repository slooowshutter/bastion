import type { Slots } from "./layouts";

export function Paper(s: Slots) {
    return <div className="ws-frame paper">
        <aside className="ws-side">{s.machine}{s.nav}{s.projects}{s.profile}</aside>
        <div className="ws-sheet">{s.header}<div className="ws-pages">
            <main className="ws-center">{s.thread}{s.composer}</main>{s.review}
        </div></div>
    </div>;
}
