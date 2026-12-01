// A 10-minute Azure Speech token for the ears and the voice of the Jarvis demo: the same Azure Speech as Bastion's own
// voice agent (part 23). The key stays in this process: AZURE_SPEECH_KEY, else read once with `az` from the company's
// resource, as tools/voice-bench does. The page gets only the token.
// ponytail: the Talk demo of prague-v1 has the same route at api/talk/token; keep one when both are merged.

import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { refused } from "../llm";

export const dynamic = "force-dynamic";

const run = promisify(execFile);
const RESOURCE = "blendai-east-us-2";
const GROUP = "blendai-foundry";
const REGION = "eastus2";

let key: Promise<string> | null = null;
const azureKey = () =>
    (key ??= process.env.AZURE_SPEECH_KEY
        ? Promise.resolve(process.env.AZURE_SPEECH_KEY)
        : run("az", ["cognitiveservices", "account", "keys", "list", "-n", RESOURCE, "-g", GROUP, "--query", "key1", "-o", "tsv"], { timeout: 30_000 }).then(({ stdout }) => {
              const found = stdout.trim();
              if (!found) throw new Error(`az gave no key for ${RESOURCE}`);
              return found;
          }));

export async function GET(request: Request) {
    const no = refused(request, false);
    if (no) return no;
    try {
        const answer = await fetch(`https://${REGION}.api.cognitive.microsoft.com/sts/v1.0/issueToken`, {
            method: "POST",
            headers: { "Ocp-Apim-Subscription-Key": await azureKey(), "Content-Length": "0" },
        });
        if (!answer.ok) throw new Error(`Azure answered ${answer.status}: ${(await answer.text()).slice(0, 200)}`);
        return Response.json({ token: await answer.text(), region: REGION });
    } catch (error) {
        // Read the key again next time: `az login` may have run since.
        key = null;
        const why = error instanceof Error ? error.message.split("\n")[0] : String(error);
        console.error("Jarvis: no Azure Speech token:", why);
        return Response.json({ error: `No Azure Speech token (${why}). Set AZURE_SPEECH_KEY or run az login.` }, { status: 503 });
    }
}
