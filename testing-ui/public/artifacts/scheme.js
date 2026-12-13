// The app that shows an artifact can ask for its theme: ?scheme=dark or ?scheme=light. Without it, the system decides.
const scheme = new URLSearchParams(location.search).get("scheme");
if (scheme === "dark" || scheme === "light") document.documentElement.style.colorScheme = scheme;
// A chat shows the page as tall as it is: the page tells the app around it its height, again each time it changes.
if (parent !== window)
    addEventListener("load", () => {
        const tell = () => parent.postMessage({ type: "bastion.size", height: Math.ceil(document.body.getBoundingClientRect().height) }, "*");
        tell();
        new ResizeObserver(tell).observe(document.body);
    });
