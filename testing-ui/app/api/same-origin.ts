// Routes that spend a key answer only the app's own page. Without this, any site open in the browser, or an artifact's
// sandboxed frame (origin "null"), could call the dev server on localhost and spend the key with no ask.

/** Why the call is refused, or null when it comes from this app's own page. */
export function notSameOrigin(request: Request, json = true): string | null {
    // Chrome and Safari say who made the call; a page of another site, or a sandboxed frame, is "cross-site".
    if (request.headers.get("sec-fetch-site") !== "same-origin") return "only the app's own page may call this";
    const origin = request.headers.get("origin");
    if (origin !== null && origin !== new URL(request.url).origin) return "only the app's own page may call this";
    // JSON makes a call from another origin ask first (a preflight), which this server never allows.
    if (json && !request.headers.get("content-type")?.startsWith("application/json")) return "the call must be JSON";
    return null;
}
