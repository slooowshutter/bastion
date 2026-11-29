// The app inside the landing page keeps its own layouts and settings, so a tour never rearranges the owner's real testing UI.
// Only the theme is shared with the page around it. Storage.prototype belongs to this window, so nothing outside the frame changes.

const SHARED = new Set(["bastion-themes.variant"]);
const key = (name: string) => (SHARED.has(name) ? name : `landing.${name}`);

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
