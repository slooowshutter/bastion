// The tour plays on a sample workspace with the app's first settings, so it keeps its own layouts and settings:
// a replay never rearranges the owner's real testing UI, and every picture starts from the same window.
// Only the theme is shared: the tour wears the theme the owner wears. As landing/app/isolate.ts, with its own prefix.

const SHARED = new Set(["pitwall-themes.variant", "pitwall-themes.custom"]);
const key = (name: string) => (SHARED.has(name) ? name : `tour.${name}`);

if (typeof window !== "undefined" && !(window as unknown as { __isolated?: boolean }).__isolated) {
    (window as unknown as { __isolated?: boolean }).__isolated = true;
    const { getItem, setItem, removeItem } = Storage.prototype;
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

export {};
