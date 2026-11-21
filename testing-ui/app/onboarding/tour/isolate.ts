// The tour plays on a sample workspace with the app's first settings, so it keeps its own layouts and settings:
// a replay never rearranges the owner's real testing UI, and every picture starts from the same window.
// Only the theme is shared: the tour wears the theme the owner wears. As landing/app/isolate.ts, with its own prefix.
//
// The page calls `isolate()` before the dock first reads its storage, and calls what it returns when it unmounts.
// The storage goes back to normal a moment later, once the dock has written its last layout into the tour's keys.

const SHARED = new Set(["pitwall-themes.variant", "pitwall-themes.custom"]);
const key = (name: string) => (SHARED.has(name) ? name : `tour.${name}`);

let holders = 0;
let own: Pick<Storage, "getItem" | "setItem" | "removeItem"> | null = null;

export function isolate(): () => void {
    holders++;
    if (!own) {
        const { getItem, setItem, removeItem } = Storage.prototype;
        own = { getItem, setItem, removeItem };
        Storage.prototype.getItem = function (name: string) {
            return getItem.call(this, key(name));
        };
        Storage.prototype.setItem = function (name: string, value: string) {
            setItem.call(this, key(name), value);
        };
        Storage.prototype.removeItem = function (name: string) {
            removeItem.call(this, key(name));
        };
    }
    return () => {
        window.setTimeout(() => {
            holders--;
            if (holders > 0 || !own) return;
            Object.assign(Storage.prototype, own);
            own = null;
        }, 0);
    };
}
