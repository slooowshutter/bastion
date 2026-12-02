// The small library Bastion adds to an artifact (docs/TODO.md 109): the page names a key of the Vault, and Bastion makes
// the call with it. The key never enters the page. The page asks the app around it; the app asks the owner the first
// time, holds the daily cap, and gives back only the answer.
//
//   const answer = await bastion.api("openrouter", "/api/v1/chat/completions", { model, messages });
(() => {
    const waiting = new Map();
    let next = 1;
    addEventListener("message", (event) => {
        if (event.source !== parent) return;
        const reply = event.data;
        if (!reply || reply.type !== "bastion.api.reply") return;
        const call = waiting.get(reply.id);
        if (!call) return;
        waiting.delete(reply.id);
        if (reply.ok) call.resolve(reply.data);
        else call.reject(new Error(reply.error));
    });
    window.bastion = {
        api(key, path, body) {
            if (parent === window) return Promise.reject(new Error("Open this page in Bastion to use your keys."));
            return new Promise((resolve, reject) => {
                const id = next++;
                waiting.set(id, { resolve, reject });
                parent.postMessage({ type: "bastion.api", id, key, path, body }, "*");
            });
        },
    };
})();
