// The app that shows an artifact can ask for its theme: ?scheme=dark or ?scheme=light. Without it, the system decides.
const scheme = new URLSearchParams(location.search).get("scheme");
if (scheme === "dark" || scheme === "light") document.documentElement.style.colorScheme = scheme;
