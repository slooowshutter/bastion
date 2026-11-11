# 07 - Terms, policy and license compliance (10 Nov 2026)

Scope: a careful reading of the current rules, not legal advice. I am not a lawyer.

How to read this report:

- VERIFIED = I read the primary source today (10 Nov 2026).
- VERIFIED (archive) = the live page blocked automated reads (openai.com) or I needed an old version. I read a Wayback Machine capture and give its date.
- UNVERIFIED = secondary source, or general knowledge that I did not read today.
- Quotes are exact. One change: where a source uses a long dash, I write " - ".
- Versions seen today: Claude Code docs refer to v2.1.305. Codex CLI latest release is `rust-v0.167.0` (6 Nov 2026), not 0.153.x.

---

## 1. Recommendation in 10 lines

1. Keep the core rule. Run the unmodified `claude` and `codex` binaries. The user logs in through the vendor's own flow. The app never reads, stores, refreshes, or forwards a token. Anthropic's current text allows exactly this, also on a hosted platform.
2. Use headless `claude -p --input-format stream-json --output-format stream-json` for chat and a real PTY for terminal tabs. Both are allowed under the owner's own Pro, Max or Ultra login today. Keep the transport behind one interface, because Anthropic says `--bare` "will become the default for `-p`" and bare mode does not read the subscription login.
3. Replace the usage reader in the current `claude-lb` wrapper. It reads Keychain tokens, refreshes them, and calls private endpoints. That breaks the brief's own rule. Use the 3 documented sources: statusline `rate_limits`, the `rate_limit_event` stream message, and `/usage` sent as a prompt (`usage_report`).
4. Do not build automatic account switching. The Anthropic Usage Policy that takes effect on 12 Nov 2026 adds "or create multiple accounts" and widens the "bypass" clause. Offer a manual, confirmed switch only. Offer the sanctioned paths first: wait for the reset, usage credits, or an API key (Max and Ultra now include monthly API credits that cover `claude -p`).
5. Codex: same pattern. Personal local use of `codex app-server` with a ChatGPT login is allowed. OpenAI states that this login "has never been permitted for commercial or hosted services". A product needs "Sign in with ChatGPT" approval or API keys.
6. Stop building this product inside Conductor as soon as possible. Conductor terms clause 2.3(vi) forbids use of Conductor for "the development ... of a competing software service or product". Copy no asset, text, icon, or name.
7. Import old work from git worktrees and from the agents' own session files (`~/.claude`, `~/.codex`). Do not ship a parser for Conductor's private database.
8. Licenses: SwiftTerm, Ghostty, Runestone, tree-sitter, GRDB, Sparkle, xterm.js (MIT), tmux (ISC), tsnet (BSD-3), alacritty_terminal and Paseo (Apache 2.0) are safe with notices. Traps: Zed is GPL-3.0 (study, copy nothing), official Mutagen builds contain SSPL code, the VS Code Marketplace and Microsoft extensions are closed to other products, CodeEditLanguages and CodeEditSymbols have no license file, Tailscale Personal is non-commercial.
9. Apple: ship the Mac app with Developer ID and notarization, not the Mac App Store (sandbox and no Sparkle). The iPhone client can go to TestFlight and the App Store as a native remote client. A macOS host can run 2 macOS guests, and can serve other people only under the leasing rules.
10. Before any sale or public release: accept Anthropic's Commercial Terms, write to Anthropic sales and OpenAI for a written answer on your exact pattern, and get a lawyer to read the Conductor and Usage Policy points.

---

## 2. Findings with evidence

### 2.0 Documents read today and their dates

| Document | Date shown | Status |
|---|---|---|
| Claude Code "Legal and compliance" (code.claude.com/docs/en/legal-and-compliance) | no date on page | VERIFIED |
| Anthropic Consumer Terms of Service | "Effective Oct 8, 2025" | VERIFIED |
| Anthropic Commercial Terms of Service | "Effective Jun 17, 2025" | VERIFIED |
| Anthropic Usage Policy (AUP) | "Effective Nov 12, 2026" (2 days from today) | VERIFIED |
| Anthropic Trademark Guidelines | "Effective Aug 1, 2024" | VERIFIED |
| Claude Code docs: authentication, headless, statusline, costs, Agent SDK overview, quickstart, TypeScript reference | live | VERIFIED |
| Support: "Use the Claude Agent SDK with your Claude plan" (15036540) | updates dated 15 Jun and 7 Oct 2026 | VERIFIED |
| Support: "Monthly API credits for Max, Ultra, and Team plans" (17154008) | live | VERIFIED |
| OpenAI Codex docs (now at learn.chatgpt.com): auth, app-server, SDK, Sign in with ChatGPT | live | VERIFIED |
| OpenAI "Sign in with ChatGPT" developer docs (developers.openai.com/siwc) | live | VERIFIED |
| OpenAI Terms of Use | "Effective: January 1, 2026" | VERIFIED (archive, 9 Nov 2026) |
| OpenAI Brand guidelines | none | VERIFIED (archive, 21 Oct 2026) |
| Conductor Customer Terms | "Last Modified: November 3, 2026" | VERIFIED |
| Apple App Review Guidelines | "Last Updated: October 16, 2026" | VERIFIED |
| Apple macOS Tahoe 26 software license | PDF | VERIFIED |
| Tailscale Terms of Service | "Last updated: August 25, 2026" | VERIFIED |

### 2.1 Anthropic: what changed in 2026 (timeline)

I compared Wayback captures of the legal page and of the Usage Policy.

| When | Change | Status |
|---|---|---|
| Jan 2026 | Server-side blocks of subscription OAuth tokens outside Claude Code. | UNVERIFIED (press) |
| By 18 Feb 2026 | Legal page said: "Using OAuth tokens obtained through Claude Free, Pro, or Max accounts in any other product, tool, or service - including the Agent SDK - is not permitted and constitutes a violation of the Consumer Terms of Service." | VERIFIED (archive, 18 Feb 2026) |
| 18 Feb 2026 | Anthropic engineer (X, @trq212): "Apologies, this was a docs clean up we rolled out that's caused some confusion. Nothing is changing about how you can use the Agent SDK and MAX subscriptions!" | VERIFIED (public embed of the post) |
| Between 1 and 13 Apr 2026 | That sentence was removed. New text: OAuth "is designed to support ordinary use of Claude Code and other native Anthropic applications." | VERIFIED (archive) |
| 4 Apr 2026 | Subscriptions stopped covering third-party harnesses such as OpenClaw. | UNVERIFIED (InfoWorld, TNW) |
| May 2026 | Anthropic announced a separate monthly "Agent SDK credit" for `claude -p`, the SDK and third-party apps from 15 Jun. | UNVERIFIED (press) |
| 15 Jun 2026 | "We've paused the previously-announced changes to Claude Agent SDK usage. For now, nothing has changed: Claude Agent SDK, claude -p, and third-party app usage still draw from your subscription limits." | VERIFIED |
| Between 16 and 30 Aug 2026 | New section "Can customers offer Claude Code in their products?" plus the "collect, store, or intermediate" sentence and the "Nor does it prevent an end user..." sentence. | VERIFIED (archive) |
| 7 Oct 2026 | Max, Ultra and Team get monthly API credits. "Nothing changes for your plan: when you're signed in with your Claude plan, the Claude Agent SDK and claude -p still draw from your subscription limits." | VERIFIED |
| Between 8 and 12 Oct 2026 | New Usage Policy posted, effective 12 Nov 2026. It rewrites "Do Not Abuse Our Platform" (see 2.1 d). | VERIFIED (archive) |
| Between 18 Oct and 10 Nov 2026 | "Ultra" added to the legal page (Max 20x was renamed Ultra). | VERIFIED |

Conclusion: the rules moved 6 times in 10 months. Design so that a rule change needs a configuration change, not a rewrite.

### 2.1 a. Third-party app starts the official `claude` CLI headless under the user's own subscription

Answer: allowed today for personal use. No written difference between the PTY and the headless stream, but the headless path has more exposure to future change.

Evidence (all VERIFIED):

- Legal page: "Nor does it prevent an end user from signing in to the unmodified Claude Code binary with their own Claude subscription, including where a platform hosts Claude Code as described under *Can customers offer Claude Code in their products?* above."
- Legal page: "Advertised usage limits for Pro, Max, and Ultra plans assume ordinary, individual usage of Claude Code and the Agent SDK."
- Support article 15036540 (7 Oct 2026): "when you're signed in with your Claude plan, the Claude Agent SDK and claude -p still draw from your subscription limits."
- Agent SDK overview: "To drive the same agent loop from a language other than Python or TypeScript, run the CLI as a subprocess with the `-p` flag and `--output-format json`." A Swift app is this case.
- Consumer Terms section 3 lists as forbidden: "Except when you are accessing our Services via an Anthropic API Key or where we otherwise explicitly permit it, to access the Services through automated or non-human means, whether through a bot, script, or otherwise." The documents above are the explicit permission for `claude -p` on a plan.

PTY versus headless:

1. Terms text: no difference. Both are the unmodified binary with the user's own login.
2. Product class: Anthropic separates "Interactive Claude Code in the terminal, IDE, desktop, or web" from "`claude -p` and the Claude Agent SDK" (API credits article). The paused June plan would have billed the second class from a separate credit. It can return.
3. Headless doc: "`--bare` is the recommended mode for scripted and SDK calls, and will become the default for `-p` in a future release." And: "In bare mode, Claude Code never reads OAuth credentials or the system keychain." When that ships, a plain `claude -p` will not use the subscription login. I found no documented opt-out flag today. UNKNOWN.
4. Do not scrape the TUI to feed a custom chat UI. It is fragile. If it is done to avoid a future rule on programmatic use, it looks like circumvention. The new Usage Policy forbids to "misrepresent the product or client being used".
5. A PTY that shows the real TUI to the person is what every terminal does. It is the lowest-risk surface.

### 2.1 b. Agent SDK with subscription (OAuth) credentials

Current rule (VERIFIED):

- Agent SDK overview and quickstart: "Unless previously approved, Anthropic does not allow third party developers to offer claude.ai login or rate limits for their products, including agents built on the Claude Agent SDK. Use the API key authentication methods described in the [Quickstart] instead."
- Legal page: "Developers building products or services that interact with Claude's capabilities, including those using the Agent SDK, should use API key authentication through Claude Console or a supported cloud provider. Anthropic does not permit third-party developers to offer Claude.ai login into their own applications, or to route requests through Free, Pro, Max, or Ultra plan credentials on behalf of their users. Moreover, developers may not collect, store, or intermediate Claude.ai credentials or session tokens - sign-in to a Claude account must complete through Anthropic's own flow."
- Usage Policy (effective 12 Nov 2026), new bullet: do not "Resell, proxy, or otherwise provide access to Claude through unauthorized means, including services that route requests through consumer subscriptions or misrepresent the product or client being used".
- Agent SDK license: "Use of the Claude Agent SDK is governed by Anthropic's Commercial Terms of Service". The TypeScript SDK and Claude Code repos say "All rights reserved". The Python SDK is MIT.

Reading:

- Personal use (developer and user are the same person, nothing offered to others): allowed. The SDK runs the Claude Code binary, the plan counts the usage (support article above). The Feb 2026 staff post said the same.
- Distributed product: you may not offer a Claude login in your app, hold tokens, or send requests for your users. What stays allowed is narrow: the user signs in to the unmodified Claude Code binary himself, through Anthropic's flow, and Anthropic bills him directly.
- UNCLEAR: whether a distributed app that uses the SDK library (not the CLI) with the user's existing local login needs "previous approval". The SDK note says approval is needed to "offer claude.ai login". The legal page protects only "the unmodified Claude Code binary". For a product, the CLI binary path is the safer reading. Ask Anthropic sales in writing.

How others comply today:

| Product | Pattern | Status |
|---|---|---|
| Conductor (local) | Bundles the first-party binaries: "Conductor comes bundled with its own installation of Claude Code and Codex". Uses the login on the machine: "By default, Conductor uses the auth tokens already saved on your machine." States: "Conductor does not bill or resell model usage." | VERIFIED |
| Conductor Cloud | "Add a personal subscription token or API key for at least one agent. If you already configured credentials in local Conductor, use Import". A hosted product that holds a subscription token conflicts with the plain text of the legal page unless Anthropic agreed ("Unless we've mutually agreed otherwise"). Do not copy this pattern. | VERIFIED text, agreement UNKNOWN |
| Zed | External agent named "Claude Agent" through the ACP adapter (`agentclientprotocol/claude-agent-acp`, Apache 2.0, built on the Agent SDK). "Claude Agent owns its own authentication and billing." The name follows Anthropic's branding rule. | VERIFIED |
| Paseo | Calls `query()` from `@anthropic-ai/claude-agent-sdk` with the user's installed Claude Code and login. But its `claude-usage-source` plugin reads the Keychain item `Claude Code-credentials` and calls `https://api.anthropic.com/api/oauth/usage`. Not a safe precedent. | VERIFIED (source read) |
| Orca, Nimbalyst, T3 Code | MIT repos. I did not audit their auth code. | UNVERIFIED |

### 2.1 c. Reading subscription usage and limits

Sanctioned (all VERIFIED in the docs):

| Source | What it gives | Notes |
|---|---|---|
| Statusline script input | `rate_limits.five_hour.used_percentage`, `rate_limits.seven_day.used_percentage`, `rate_limits.*.resets_at` | "appears only for claude.ai Pro, Max, and Ultra subscribers ... only after the first API response in the session". TUI only. |
| Stream message `SDKRateLimitEvent` | `type: "rate_limit_event"`, `rate_limit_info.status` = `allowed`, `allowed_warning` or `rejected`, `resetsAt`, `utilization`, `errorCode: "credits_required"` | Arrives in `--output-format stream-json`. This is the trigger for the "limit reached" UI. |
| `/usage` sent as a prompt | `usage_report` (`SDKUsageReport`) with `rate_limits.limits[]` (percent, `resets_at`, scope) and `extra_usage` | Needs a claude.ai login session. "A `claude setup-token` token ... doesn't qualify by default, because it carries only the `user:inference` scope." Marked experimental. |
| `/usage` in the TUI | Plan usage bars | For the person. |
| `claude auth status` | JSON: `authMethod`, `configDirectory`, logged in or not | Auth state only, no usage. |
| OpenTelemetry export | tokens, cost, events | For metrics, not plan limits. |
| Link to `https://claude.ai/settings/usage` | Full usage page | Always safe. |

Not sanctioned:

- Reading the Keychain item `Claude Code-credentials` or `~/.claude/.credentials.json`.
- Calling `api.anthropic.com/api/oauth/usage` or `/api/oauth/profile` with that token. These endpoints are not in the public docs.
- Refreshing the token yourself with Claude Code's OAuth client ID.

Why: the legal page says OAuth "is designed to support ordinary use of Claude Code and other native Anthropic applications", and Anthropic "may ... enforce these restrictions ... without prior notice". The costs doc also shows that the usage endpoint is rate limited ("most often because the usage endpoint is rate limited").

Finding on the owner's machine (VERIFIED, local file `~/.local/bin/claude-lb`): the wrapper does all 3 unsanctioned actions. It runs `security find-generic-password -s "Claude Code-credentials..."`, posts a `refresh_token` grant to `platform.claude.com/v1/oauth/token` with Claude Code's client ID and writes the result back to the Keychain, and calls `/api/oauth/usage` and `/api/oauth/profile`. Its User-Agent is the honest string `claude-lb`, so it does not pose as Claude Code. It also has `claude-lb auto` ("switch to the account with the most room left"). This is the first thing to remove.

### 2.1 d. Several subscriptions, and switching a conversation to a second account

Is it allowed to hold several subscriptions? No clause that I read forbids it. Evidence:

- Official doc, "Log in with multiple accounts": "To stay signed in to multiple accounts at once, such as work and personal accounts, give each account its own configuration directory. ... set the `CLAUDE_CONFIG_DIR` environment variable". VERIFIED. This is the sanctioned mechanism. Note the example is work plus personal, not capacity.
- Support: "We only allow a maximum of three Claude accounts to be verified with the same phone number." VERIFIED. So more than one account per person is expected, with a cap of 3 per phone number.
- Anthropic engineer, 18 Feb 2026 (X): "it's not against terms of service to have multiple MAX accounts, though sometimes people are using multiple MAX accounts to do things like resell tokens which of course is" (the public embed cuts the text here). VERIFIED post, but it is informal, 9 months old, and older than the new Usage Policy.
- Press reports of bans of people with several Max accounts in Feb 2026, some later called false positives. UNVERIFIED.

Clauses that could apply to switching at the limit (VERIFIED):

- Consumer Terms section 3: "You also must not abuse, harm, interfere with, or disrupt our Services, including, for example, introducing viruses or malware, spamming or DDoSing Services, or bypassing any of our systems or protective measures."
- Consumer Terms section 2: "You may not share your Account login information, Anthropic API key, or Account credentials with anyone else. You also may not make your Account available to anyone else."
- Usage Policy, effective 12 Nov 2026: "Coordinate malicious activity across multiple accounts, or create multiple accounts, to avoid detection, circumvent product guardrails, or generate identical or similar inputs that otherwise violate our Usage Policy".
- Same: "Intentionally bypass or interfere with capabilities, restrictions, or guardrails established within our products, including by circumvention of the account sign-up or log-in process or by instructing the model to produce harmful outputs (e.g., jailbreaking or prompt injection), without prior authorization from Anthropic".
- Same: "Use stolen, fraudulent, or unauthorized payment methods, or otherwise evade payment for our services".
- Same: "Circumvent a ban through the use of a different account, such as the creation of a new account, use of an existing account, or providing access to a person or entity that was previously banned".
- Legal page: "Advertised usage limits ... assume ordinary, individual usage".
- Consumer Terms section 12: "We may suspend or terminate your access to the Services (including any Subscriptions) at any time without notice to you if we believe that you have breached these Terms ... you will not be entitled to any refund."

What changed in the new Usage Policy (old text effective 15 Sep 2025, read in the 1 Oct 2026 capture):

- Old: "Coordinate malicious activity across multiple accounts to avoid detection or circumvent product guardrails..." New: adds ", or create multiple accounts,".
- Old: "Intentionally bypass capabilities, restrictions, or guardrails established within our products for the purposes of instructing the model to produce harmful outputs". New: the limit to harmful outputs is gone. Any intentional bypass of a "restriction" is covered.
- New bullets: "evade payment" and "Resell, proxy, or otherwise provide access to Claude through unauthorized means".

Is a usage limit a "restriction ... established within our products"? UNCLEAR. A plain reading says it can be. Each account still stays inside its own paid limit, and the support page lists the official choices at a limit: upgrade, "Enable usage credits", "Switch to a Claude Console account and purchase API usage credits", or "Wait until your usage limits reset". A second subscription is not in that list.

Risk rating:

| Design | Risk | Why |
|---|---|---|
| (i) Manual switch, one click by the user, each time | Low to medium | Multiple accounts are documented and a staff post says they are allowed. The person decides each time. The residual risk is the new "create multiple accounts ... circumvent" wording and automated abuse detection on one device. |
| (ii) Automatic switch when a limit is reached | Medium to high | It is a program whose purpose is to get past a limit. It looks like the account rotation and load-balancing tools that the 2026 enforcement targeted. If one account is banned, use of the others can become "Circumvent a ban through the use of a different account". All subscriptions are lost without refund. |
| Automatic choice of the account with the most room for each new chat (`claude-lb auto`) | Medium | Same pattern, weaker form. |

What a conservative design does:

1. One account per chat, chosen by the user, always visible in the UI.
2. At a limit (`rate_limit_event` with `status: "rejected"`), show the reset time and 4 choices in this order: wait and continue at the reset (Claude Desktop does this itself since Aug 2026), open usage credits (`/usage-credits`), continue this chat on an API key, or "Continue on account B" with a confirmation.
3. No automatic rotation, no round robin, no background poll of every account.
4. The API key path is sanctioned and now partly free: "API credits cover ... the Claude Agent SDK and claude -p when you run them with an API key from your linked Claude Console organization." Max gives $100 per month, Ultra $200.
5. A maximum of 3 accounts, all owned, paid and used by the same person. Never share a login.
6. Consider 1 Ultra plan in place of several Max plans. It is the vendor's own answer to "more capacity".
7. Ask Anthropic in writing. The legal page invites it: "For questions about permitted authentication methods for your use case, please contact sales."

The `--resume` across accounts is a local file operation on the user's own transcripts. I found no rule on it. The risk is in the switch, not in the resume.

### 2.1 e. Remote hosts

The user logs in with `claude` on a server or VM that he controls: no rule against it. Evidence (VERIFIED):

- Authentication doc: on macOS, when the Keychain is "locked in an SSH session, Claude Code stores your login in `~/.claude/.credentials.json` with file mode `0600`". On Linux this file is the normal store.
- Claude Desktop itself has "SSH sessions". Remote Control is built for "a Claude Code session running on your machine".
- `claude setup-token` exists "For CI pipelines, scripts, or other environments where interactive browser login isn't available".
- The login flow works in a remote terminal: "If your browser shows a login code instead of redirecting back after you sign in, paste it into the terminal".

Hosted product, each user logs in on their own VM, a third party operates the VM. The legal page covers this case directly:

- "Unless we've mutually agreed otherwise, preinstalling or running Claude Code in your products or services (e.g. in hosted sandboxes or other agent infrastructure) requires agreeing to our Commercial Terms of Service and complying with the conditions below:"
- "The Claude Code binary must not be modified. Claude Code must be installed and run as published by Anthropic, and customers may not remove, disable, or restrict any authentication method built into it (including methods that permit signing in with a Claude account or the user's own API key)."
- "Customers may not pay for, resell, or intermediate Claude usage on their end users' behalf. Each end user must authenticate with their own Anthropic API key, Claude subscription plan credentials, or 3P inference provider credential ... That usage is billed directly to the end user under their own agreement with Anthropic".

So it is allowed with 4 conditions: Commercial Terms accepted, unmodified binary with all login methods, no payment or resale or proxy of usage, and no credential handling by the operator.

What "Anthropic bans third parties from storing Claude logins" means in the current text. The sentence is: "developers may not collect, store, or intermediate Claude.ai credentials or session tokens - sign-in to a Claude account must complete through Anthropic's own flow." My reading:

- Forbidden: a login screen of your own, a field where the user pastes a `setup-token` value, a database or vault of user tokens, copying a token from the user's laptop to your cloud, a proxy that adds the token to requests.
- Allowed: the Claude Code binary writes its own credential file inside the user's VM after the user ran `/login` in a terminal.
- UNCLEAR: that file still sits on a disk that the operator runs. Snapshots, backups and base images that contain `~/.claude/.credentials.json` could count as "store". A conservative operator keeps the file on a per-user encrypted volume, keeps it out of snapshots and images, and has no tool that reads it. Get this confirmed by Anthropic before a hosted launch.

### 2.1 f. Branding

VERIFIED text:

- Legal page: "You can accurately say, in plain text, that your product has Claude Code preinstalled or that it runs Claude Code. But you can't use the Claude Code or Anthropic names or logos as part of your own product, feature, or company name, in your own logo, or in a way that suggests Anthropic built, endorses, or is partnered with your product. Any other use of Anthropic's names or logos is governed by our Trademark Guidelines and requires our written permission."
- Agent SDK branding (for SDK integrations). Allowed: "\"Claude Agent\", preferred for dropdown menus", "\"Claude\", when within a menu already labeled \"Agents\"", "\"{YourAgentName} Powered by Claude\"". Not permitted: "\"Claude Code\" or \"Claude Code Agent\"" and "Claude Code-branded ASCII art or visual elements that mimic Claude Code". "Your product should maintain its own branding and not appear to be Claude Code or any Anthropic product."
- Trademark Guidelines: "You may only use our trademarks as specifically permitted by us and only in materials we approve beforehand."

Rules for the design team:

1. Product, feature and company names contain no "Claude", "Claude Code", "Anthropic", "Codex", "GPT" or "ChatGPT".
2. Model picker: text labels only. Group "Claude" with exact model names (for example "Fable 5.2", "Opus 4.7"). One plain line such as "Runs the Claude Code CLI on your host" is allowed.
3. No Claude or Anthropic logo, spark icon, or Claude Code ASCII art without written permission. For a private build nobody else sees, this is a low risk. For any public build or screenshot, follow the rule.
4. Do not style the chat so that it looks like Claude Code or Claude Desktop.

### 2.2 OpenAI and Codex

License: `openai/codex` is Apache 2.0 with a NOTICE file (VERIFIED, GitHub). The CLI, the SDK and the app-server are open source. The IDE extension and Codex cloud are not. Apache 2.0 gives no trademark right.

a. Run the official `codex` CLI or `codex app-server` as a subprocess under the user's own ChatGPT login. Allowed for personal and local use. Evidence (VERIFIED):

- App-server doc: "Codex app-server is the interface Codex uses to power rich clients ... Use it when you want a deep integration inside your own product: authentication, conversation history, approvals, and streamed agent events."
- Same doc, "Auth endpoints": "If you've built a local or open-source application using Codex app-server authentication, you can continue using it, though we recommend migrating to Sign in with ChatGPT so users have greater control over and visibility into their usage. ... App-server authentication has never been permitted for commercial or hosted services. We launched Sign in with ChatGPT to support these use cases".
- Auth doc: "Use API key authentication for programmatic Codex CLI workflows, such as CI/CD jobs. Don't expose Codex execution in untrusted or public environments."

b. Subscription in third-party apps. "Sign in with ChatGPT" (SIWC) is the official route (VERIFIED):

- "Sign in with ChatGPT is currently available to selected commercial partners through a limited trial. ChatGPT plan usage is available to all open-source partners and selected private clients."
- "These docs explain ChatGPT plan usage for open-source and locally hosted apps. If you're interested in offering it in a paid or remotely hosted app, complete the interest form."
- Plans: "Eligible ChatGPT Plus and Pro users". Scopes for plan usage: `offline_access resource.invoke chatgpt.tokens.use.direct`. Codex app-server can run on the SIWC token (`ACCESS_TOKEN` in the child environment).
- Conductor is in OpenAI's list of "Apps with ChatGPT plan usage". OpenClaw, OpenCode, Pi and T3 are in the open-source list.
- The launch date (reported as autumn 2026) is UNVERIFIED. The help-center article 20001542 returned HTTP 403 to automated reads.

Reading: a personal, local, closed-source app is "local", so app-server login is tolerated ("you can continue using it"). A paid or hosted product must use SIWC with approval, or API keys. A closed-source paid Mac app that only drives the user's own local `codex` login is a grey case: it is "commercial". Ask OpenAI through the interest form before selling.

c. Usage and limits. Sanctioned through app-server (VERIFIED): `account/read`, `account/rateLimits/read`, `account/rateLimits/updated` (notification), `account/usage/read`. Link to `https://chatgpt.com/settings/usage`. Do not read `~/.codex/auth.json` yourself: "treat `~/.codex/auth.json` like a password: it contains access tokens."

d. Several accounts and limits. OpenAI Terms of Use, "What you cannot do" (VERIFIED, archive): "Interfere with or disrupt our Services, including circumvent any rate limits or restrictions or bypass any protective measures or safety mitigations we put on our Services." And: "You may not share your account credentials or make your account available to anyone else". The SIWC docs allow an account picker ("Use a different ChatGPT account"), and state "OpenAI does not silently switch the request to another billing path." OpenAI names rate limits in plain words, so automatic account switching for Codex is high risk. Manual choice between a work and a personal account is expected.

e. Remote hosts (VERIFIED). OpenAI documents all of it: `codex login --device-auth`, copying `~/.codex/auth.json` to a headless machine with `scp`, and `ssh -L 1455:localhost:1455`. The SIWC docs have a "Self-hosted VMs" page: "Transfer the selected registration's protected credential file to the tool's documented VM path over a secure channel such as SSH." A hosted product run by a third party needs SIWC approval or API keys (see a).

Branding (VERIFIED, archive of openai.com/brand): "We do not permit the use of OpenAI models or \"GPT\" in product or app names because it confuses end users." "If you are not an official partner, please don't use \"collaborated with,\" \"worked with,\" or \"partnered with,\" in any form." Logo don'ts include "Use the logo without permission or outside OpenAI's terms." You may "reference a specific model but be precise and accurate". With SIWC, the button is labeled "Continue with ChatGPT" with approved branding, and the composer shows "Using ChatGPT plan" with a "Manage usage" link.

### 2.3 Conductor

Contract (VERIFIED, conductor.build/terms, party is still Melty Labs, Inc., "Last Modified: November 3, 2026"):

- 2.3: Customer shall not "(i) copy, modify, or create derivative works of any Conductor IP, whether in whole or in part; ... (iii) reverse engineer, disassemble, decompile, decode, adapt, or otherwise attempt to derive or gain access to any software component of the Platform, in whole or in part; ... (vi) access or use any Conductor IP for purposes of competitive analysis of Conductor or the Platform, the development, provision, or use of a competing software service or product, or any other purpose that is to Conductor's detriment or commercial disadvantage ... (xi) access or collect data from the Platform using automated means (without our prior permission) ...".
- "Platform" includes the "Client-Side Software", so the Mac app is covered.
- 8.2: "Customer owns all right, title, and interest ... in and to the Customer Data and Output."
- 12.3: on termination, "Customer shall immediately discontinue use of the Conductor IP and ... delete, destroy, or return all copies of the Conductor IP".
- 12.4: "This Section 12.4 and Sections 1, 2.4(c), 5, 7, 8, 9, 10, 11, 12.3, and 13 survive ... No other provisions of this Agreement survive". Section 2.3 is not in the list. Confidentiality (section 7) lasts 3 more years.

Important consequence: clause 2.3(vi) covers more than copying. It forbids use of Conductor as a tool to analyze Conductor or to develop a competing product. This design work runs inside Conductor workspaces today. For a private tool the practical risk is low. For a later commercial product it is a real exposure, and Meta now owns the rights.

What is safe when you build a similar product from scratch (general law, UNVERIFIED as legal advice):

- Ideas, features, workflows and functional layouts are not protected by copyright. US law: "In no case does copyright protection for an original work of authorship extend to any idea, procedure, process, system, method of operation, concept, principle, or discovery" (17 U.S.C. 102(b), VERIFIED text). A sidebar of workspaces, a chat in the center, a diff and a terminal on the right are functional and common.
- Protected: code, icons, illustrations, sounds, exact UI text, documentation, the name and logo, and a distinctive non-functional look (trade dress).

Practical rules for the design team:

1. Do the work outside Conductor. Use plain `claude` in a terminal, or the new tool itself once it runs. Move this project out before more design and code are produced.
2. Do not open, decompile, unpack or inspect the Conductor app bundle, its binaries, its bundled scripts, its network traffic or its database schema to learn how it works.
3. Write the feature list from public material (website, docs, changelog) and from memory of use, in your own words. Keep dated notes that show independent design.
4. Copy nothing: no icon, image, sound, color palette, font choice, animation timing, onboarding text, tooltip, shortcut sheet, settings wording, or doc sentence. Do not paste Conductor screenshots into specs. Describe the behavior in words.
5. Choose your own names. Do not reuse "Conductor", city-named workspaces, "Cloud Computer", "Passport", or Conductor's configuration file and key names as product vocabulary. Generic words (workspace, checks, setup, run) are fine.
6. Change the visual identity on purpose: different spacing, shapes, status marks and empty states. The result must not be mistaken for Conductor.
7. No "Conductor" in the product name, bundle ID, domain, or keywords. A factual sentence such as "import your old worktrees" is safer than "Conductor replacement". Ask a lawyer before comparative marketing.
8. Do not use the Conductor API or cloud to build or test the new product.

Importing the user's own data:

- The data is the user's (8.2), and Conductor's own FAQ tells users to copy it: "Conductor stores files at `~/Library/Application Support/com.conductor.app` and `~/conductor`. Claude Code and Codex store files in `~/.claude` and `~/.codex`." VERIFIED.
- Safe sources, no Conductor format involved: `git worktree list --porcelain` in each repository, the worktree folders under `~/conductor/workspaces/`, branch names, Claude Code transcripts in `~/.claude/projects/`, Codex sessions in `~/.codex/`.
- Risky: a shipped importer that parses Conductor's private database. It needs knowledge of their schema (2.3(iii)) and is automated collection from the Client-Side Software (2.3(xi)). For a one-time private migration the risk is low. For a product feature, ask a lawyer first, or let the user point at folders.

### 2.4 Open-source licenses

All licenses below are VERIFIED today through the GitHub API or the license file, unless marked.

| Part | License | Closed-source personal app | Later commercial product | Trap |
|---|---|---|---|---|
| Paseo (`getpaseo/paseo`) | Apache 2.0 (custom preamble, GitHub shows "NOASSERTION") | Free to read and reuse | Keep license and notices, state changes, patent grant ends if you sue | Its usage plugin reads Keychain tokens. Do not copy that code path. |
| SwiftTerm | MIT | No duty | Include the copyright and license text | None |
| Ghostty and libghostty | MIT | No duty | Include notice | Do not use the Ghostty name or icon |
| CodeEditSourceEditor, CodeEditTextView | MIT | No duty | Include notice | Depends on `CodeEditLanguages` (pinned 0.1.20) and `CodeEditSymbols` (0.2.3). Both repos have NO license file today. No license means all rights reserved. Get it fixed upstream or avoid before you distribute. |
| TextFormation, swift-tree-sitter, Neon | BSD-3-Clause | No duty | Include notice, no endorsement use of names | The GitHub API now redirects the old ChimeHQ paths to new owners (`johnrbent/TextFormation`, `tree-sitter/swift-tree-sitter`, `slsrepo/Neon`). Pin exact versions. |
| Runestone | MIT | No duty | Include notice | None |
| tree-sitter core | MIT | No duty | Include notice | None |
| tree-sitter grammars | Mostly MIT (20 checked). `tree-sitter-elixir` is Apache 2.0 | No duty | One notice per grammar | Check each grammar you bundle. Query files (`highlights.scm`) copied from Zed or Neovim carry those projects' licenses. |
| Zed (`zed-industries/zed`) | "GPL-3.0-or-later, with Apache-2.0 components where marked". `gpui`, `gpui_macos`, `sum_tree` are Apache 2.0. `editor`, `terminal`, `remote`, `remote_server`, `collab`, `rpc`, `acp_thread`, `agent_ui` are GPL-3.0-or-later | Reading is fine. Copying GPL code into the app is fine only while nobody else gets the app | Any copied GPL code forces the whole app to GPL-3.0 with source | COPYLEFT. No AGPL is left: CI now rejects it ("First-party crates must use LICENSE-GPL or LICENSE-APACHE"). The question's "AGPL server parts" is out of date. Rule: read Zed for ideas, close the tab, write your own code. |
| VS Code (`microsoft/vscode`) | MIT for Code - OSS. The shipped product is "released under a traditional Microsoft product license" | Read and reuse MIT code | Include notice | The Marketplace: "alternative products including those built on a fork of the Code - OSS Repository, are not permitted to access the Visual Studio Marketplace." Extensions: "we do not license extensions from Microsoft or its affiliates that are published to and acquired from the Visual Studio Marketplace for use outside of the Visual Studio family of products". Use Open VSX (`eclipse-openvsx/openvsx`, EPL-2.0 server, each extension has its own license). |
| Mutagen | MIT, plus an `sspl` directory. "From Mutagen v0.17 onward, SSPL-licensed code is included by default in official Mutagen release builds." | Personal use is fine | Do not ship or host the official build. Build without `--sspl`, or avoid | SOURCE-AVAILABLE. SSPL section 13 demands the source of your whole service if you offer the function as a service (general knowledge, SSPL text not read today). Copyright holder is Docker, Inc. Last push 22 Apr 2026. |
| tmux | ISC | No duty | Notice only if you bundle the binary | Bundles need libevent (BSD) notices too. Simplest: use the host's tmux. |
| Sparkle | MIT, with bundled bsdiff (BSD-2) and other notices | No duty | Include the full Sparkle license file | Not allowed in the Mac App Store |
| GRDB.swift | MIT | No duty | Include notice | None (SQLite is public domain) |
| alacritty_terminal | Apache 2.0 | No duty | License, NOTICE, state changes | None |
| xterm.js | MIT | No duty | Include notice | None |
| Tailscale client, `tsnet`, `libtailscale` | BSD-3-Clause | No duty | Include notice, no use of the Tailscale name to endorse | The Mac and iOS GUI apps are not open source. "WireGuard" and "Tailscale" are trademarks. |
| Tailscale service plans | Contract, not a license | Personal plan is free | A business use needs a paid plan (Standard is $8 per user per month) | "This is a free plan and is only suitable for non-commercial use of Tailscale." Terms 2.3 also forbid to "commercially exploit any part of the Services" or "resell" them. If customers bring their own tailnet, each uses their own plan. |
| Claude Code binary, TypeScript Agent SDK | "All rights reserved. Use is subject to Anthropic's Commercial Terms of Service." | Use the installed binary | Bundling is "preinstalling": allowed only under the legal-page conditions | Not open source. Do not patch, repack or strip it. |
| Codex CLI | Apache 2.0 | No duty | May bundle with license and NOTICE | No trademark grant |

General rule for the personal build: permissive licenses ask for notices when you distribute. Add an "Acknowledgements" screen from day 1, generated from the dependency list. It costs 1 hour now and removes the task later.

### 2.5 Apple

App Review Guidelines (VERIFIED, "Last Updated: October 16, 2026"):

- 2.5.2: "Apps should be self-contained in their bundles, and may not read or write data outside the designated container area, nor may they download, install, or execute code which introduces or changes features or functionality of the app, including other apps." The iPhone client runs no downloaded code. All code runs on the user's host. Remote terminal and SSH clients ship under this rule (UNVERIFIED examples: Blink, Termius, the Claude app's Remote Control).
- 4.2: "Your app should include features, content, and UI that elevate it beyond a repackaged website." A native client passes. 4.2.7(e): "Thin clients for cloud-based apps are not appropriate for the App Store." That rule is for remote desktop mirrors. Present the app as a native client for the user's own machine, not as a window on a cloud app.
- 2.1: "provide either an active demo account or fully-featured demo mode". App Review needs a reachable demo host or a built-in demo mode. Plan for it.
- 5.2.2: "If your app uses, accesses, monetizes access to, or displays content from a third-party service, ensure that you are specifically permitted to do so under the service's terms of use. Authorization must be provided upon request." Apple can ask for proof that the Anthropic and OpenAI use is allowed. Keep the written answers from 2.1 and 2.2.
- 4.1(c): "You cannot use another developer's icon, brand, or product name in your app's icon or name, without approval from the developer." 5.2.1 says the same for trademarks.
- 3.1.1: "If you want to unlock features or functionality within your app, (by way of example: subscriptions ...), you must use in-app purchase." A hosted plan sold in the iPhone app needs in-app purchase. 3.1.3(b) lets a multiplatform service give access to what was bought elsewhere "provided those items are also available as in-app purchases within the app". 3.1.3(f) exempts free companions to a paid "Web Hosting" tool if there is "no purchasing inside the app, or calls to action". 3.1.1(a): link entitlements "are not required for developers to include buttons, external links, or other calls to action in their United States storefront apps." Other regions differ. Ask a lawyer before you sell a plan.
- 2.4.5 (Mac App Store only): apps "must be appropriately sandboxed", "may not download or install standalone apps, kexts, additional code", and "must use the Mac App Store to distribute updates; other update mechanisms are not allowed." A local IDE with terminals, agents and Sparkle does not fit. Use Developer ID.
- 5.1.1(i): "All apps must include a link to their privacy policy".

TestFlight (VERIFIED): up to 100 internal testers with no review. External testers (up to 10,000) need the "first build already approved by App Review for TestFlight".

Developer ID and notarization for the Mac app (VERIFIED, Apple docs): "all software built after June 1, 2019, and distributed with Developer ID must be notarized." Requirements: a "Developer ID" certificate, "Enable the Hardened Runtime", "a secure timestamp", no `com.apple.security.get-task-allow`. Tools: `xcrun notarytool submit ... --wait`, then `xcrun stapler staple`. "Notarization of macOS software is not App Review." For a build that only the owner runs, a local build is enough.

macOS virtualization (VERIFIED, macOS Tahoe 26 license):

- 2B(iii): you may "install, use and run up to two (2) additional copies or instances of the Apple Software ... within virtual operating system environments on each Apple-branded computer you own or control that is already running the Apple Software, for purposes of: (a) software development; (b) testing during software development; (c) using macOS Server; or (d) personal, non-commercial use."
- The grant "does not permit you to use the virtualized copies ... in connection with service bureau, time-sharing, terminal sharing, relay service or other similar types of services", except under Section 3.
- Section 3 (leasing): "each lease period must be for a minimum period of twenty-four (24) consecutive hours", "the End User Lessee must have sole and exclusive use and control of the Apple Software and the Apple-branded hardware", only for "Permitted Developer Services", and "Each Lessor must provide Apple with advance notice".

Consequences: the home Mac can run 2 macOS guests for the owner's own development. macOS guests only on Apple hardware. A Mac host offered to other people must be a whole machine leased for 24 hours or more (the AWS EC2 Mac and MacStadium model, UNVERIFIED). A shared multi-tenant Mac for customers is not allowed. Linux VMs have none of these limits.

### 2.6 Data and privacy if other people use it

With no server of ours, code and chats go only between the user's devices, the user's host, and the model vendor under the user's own agreement. We are not a processor of that data. What still applies:

1. Update checks. Sparkle fetches an appcast from our server. The server log has IP address, time and app version. That is personal data in the EU. Keep logs short, send no system profile, say it in the policy.
2. Crash reports. Opt-in only. Strip paths, prompts, code, hostnames and branch names before upload.
3. Analytics. None by default is the simple answer. Any product analytics must be opt-in and listed in the policy.
4. Push notifications for the iPhone client need a small relay that holds the APNs key. That is a server of ours. Send no content in the payload, only "agent needs you".
5. A privacy policy is required for the App Store (5.1.1(i)) and the App Privacy answers must match the real behavior.
6. Tell users that prompts and code go to Anthropic or OpenAI under their own account terms, and that Tailscale sees connection metadata under its own policy.
7. The host daemon runs commands with the user's rights. State it. Ship end-to-end encryption or a private network between client and host, and never open the port to the internet by default.
8. If a hosted plan is sold later, all of this changes: we become a processor, with a DPA, GDPR duties, breach duties and data location questions. Ask a lawyer first.

### 2.7 Compliance checklist for the architecture

Must:

1. Run the vendor binary as published: `claude` and `codex`, unpatched, with every login method left available.
2. Let the user log in inside a real terminal (`claude` then `/login`, `codex login` or `codex login --device-auth`). The browser step is the vendor's page.
3. Bind each chat to one account that the user chose. Show the account on screen.
4. Read usage only from documented surfaces (2.1 c and 2.2 c).
5. Let the vendor bill the user directly. The app adds no markup and no pooled key.
6. Identify the client honestly. Do not change `User-Agent`, entrypoint variables or client IDs to look like another client.
7. Keep per-user isolation on any shared host: one OS user, one `CLAUDE_CONFIG_DIR` and one `CODEX_HOME` per person.
8. Ship third-party license notices. Keep a dependency license list in the repository.
9. Sign with Developer ID and notarize any build that another person runs.
10. Keep a dated log of vendor answers and of the terms versions you relied on. Re-read the 4 Anthropic pages and the Codex auth page before each release.

Must not:

1. Read, copy, export, refresh, log, sync or transmit an OAuth token, the Keychain item, `.credentials.json`, or `auth.json`.
2. Call private endpoints (`/api/oauth/usage`, `/api/oauth/profile`, the token endpoint, ChatGPT `backend-api`).
3. Show your own Claude or ChatGPT login form, or ask the user to paste a token (`setup-token` output included) into the app or a cloud.
4. Switch accounts automatically, rotate accounts, or pool accounts to raise capacity.
5. Share one account between people, or let a second person use the owner's host with the owner's login.
6. Proxy model requests through a server of yours, or pay for users' model usage.
7. Use "Claude", "Claude Code", "Anthropic", "Codex", "GPT", "ChatGPT" or "Conductor" in product, feature or company names, or their logos without written permission.
8. Copy code from Zed (GPL), ship official Mutagen builds (SSPL), connect to the VS Code Marketplace, or bundle Microsoft extensions.
9. Copy any Conductor asset, text or schema, or use Conductor to build or analyze for this product.
10. Offer macOS guests or a shared Mac to other people outside Apple's leasing rules.

Ask a lawyer (and the vendor) before selling:

1. Anthropic: Commercial Terms acceptance, the exact hosted-VM pattern, whether the credential file on an operator disk is "store", whether the Agent SDK with a user's local login needs approval, and whether your product "competes" (Consumer Terms section 3: no use "To develop any products or services that compete with our Services"; Commercial Terms D.4 is similar). Many products of this kind exist, but the clause is broad.
2. Anthropic: a written answer on manual multi-account switching under the 12 Nov 2026 Usage Policy.
3. OpenAI: SIWC approval for a paid or hosted app, and whether a paid local app may rely on the user's `codex login`.
4. Conductor and Meta: clause 2.3(vi) history, any importer for Conductor data, comparative marketing, trade dress.
5. Apple: in-app purchase versus external purchase for a hosted plan per region, and the Section 3 leasing notice for any Mac hosting.
6. Tailscale: plan and terms if the product depends on or embeds Tailscale for paying users.
7. Privacy: policy, DPA and GDPR role once any server of yours touches user data.
8. Trademarks: clearance of your own product name.

---

## 3. Options compared

### 3.1 How to run Claude

| Option | Personal use today | Distributed app | Hosted by a third party | Exposure to rule changes |
|---|---|---|---|---|
| A. Real TUI in a PTY (terminal tab) | Allowed | Allowed: user signs in to the unmodified binary | Allowed with the 4 conditions | Lowest. It is "ordinary use". |
| B. Headless `claude -p` stream-json (chat UI) | Allowed, counts on the plan | Allowed on the same basis as A, product must not handle login | Same as A | Medium. `--bare` default is announced. A separate credit for programmatic use was announced, then paused. |
| C. Agent SDK library with the local login | Allowed, counts on the plan | UNCLEAR, "Unless previously approved" | UNCLEAR | Medium to high |
| D. API key (Console, Bedrock, Vertex, Foundry) | Allowed | Allowed, the documented default for developers | Allowed if each user brings a key or the customer's own key | Lowest legal risk, highest cost |
| E. Own client with the subscription token | Forbidden | Forbidden | Forbidden | n/a |

Choice: A for terminals, B for chat, D as the fallback, all behind one "agent transport" interface. C only if B stops working with a subscription and Anthropic confirms it.

### 3.2 How to read usage

| Option | Sanctioned | Works for an idle account | Notes |
|---|---|---|---|
| `rate_limit_event` in the stream | Yes | No | Free, arrives during work |
| `/usage` as a prompt, `usage_report` | Yes (experimental type) | Yes, with a short session per account | Test that it makes no model call |
| Statusline `rate_limits` | Yes | No | TUI sessions only. A statusline script can write the JSON to a file. |
| Link to claude.ai usage page | Yes | Yes | Manual |
| Keychain token plus `/api/oauth/usage` (today's `claude-lb`, Paseo plugin) | No | Yes | Remove |

### 3.3 What to do when an account reaches its limit

| Option | Risk | Cost | Notes |
|---|---|---|---|
| Wait, continue at reset time | None | Time | Claude Desktop does this itself |
| Usage credits on the same account | None | Pay per use | `/usage-credits` |
| API key for this chat | None | $100 or $200 monthly credit is included on Max or Ultra, then pay per use | Covers `claude -p` and the SDK only |
| One larger plan (Ultra) | None | $200 per month | Replaces several Max plans |
| Manual switch to another own account | Low to medium | Second subscription | User confirms each time |
| Automatic switch | Medium to high | Loss of all accounts if judged a bypass | Do not build |

---

## 4. Risks and unknowns

1. The Usage Policy of 12 Nov 2026 is new. Nobody knows yet how Anthropic applies "create multiple accounts" and "bypass ... restrictions" to people with several paid plans. The only statement in favor is an informal post from Feb 2026.
2. `--bare` as the default for `-p`: no date, no documented opt-out. Headless chat on a subscription can break in a point release.
3. The paused "programmatic usage credit" can return. Then `-p` and SDK usage would leave the plan limits, and PTY use would not.
4. Enforcement is automatic and without notice. A false positive bans first and explains later. Several accounts on one device raise that chance.
5. The legal page has no date and no change log. It changed at least 4 times in 2026. Watch it (a weekly diff job on the 4 Anthropic URLs is enough).
6. "Store" for a credential file on an operator's disk is undefined. So is "previously approved" for the Agent SDK.
7. OpenAI: "commercial" is undefined for a paid local app. SIWC for paid or hosted apps is by invitation.
8. Conductor: the 2.3(vi) exposure already exists for work done so far. The clause does not survive the end of the agreement, but past use is past use. Meta's enforcement appetite is unknown.
9. `CodeEditLanguages` and `CodeEditSymbols` have no license file. The maintainers probably intend MIT, but the files do not say so.
10. Apple review of a remote agent client is a judgment call (2.5.2, 4.2.7(e), 5.2.2). A demo host is mandatory.
11. I could not read the OpenAI help-center article or openai.com live (HTTP 403). The Terms of Use and brand rules come from Wayback captures dated 9 Nov and 21 Oct 2026.
12. I did not read Anthropic's Supported Regions policy, the Privacy Policy, or OpenAI's Services Agreement in detail. None changes the conclusions above for a personal build.

---

## 5. What to prototype first

1. Sanctioned usage feed. Run `claude -p --input-format stream-json --output-format stream-json --verbose` under one `CLAUDE_CONFIG_DIR`. Capture `rate_limit_event`. Send `/usage` as a prompt and check that `usage_report` arrives and that no model call is billed. Repeat per account. Then delete the token code from `claude-lb`.
2. Limit flow. Force or wait for a `rejected` event. Build the 4-choice sheet (wait, usage credits, API key, manual switch). Test "continue at reset" with `resetsAt`.
3. API key fallback. Claim the monthly API credits into a Console organization. Resume the same session with `ANTHROPIC_API_KEY` set for that one process. Confirm the chat continues and the credit is used.
4. Bare-mode watch. On each Claude Code update, run a fixed test: `claude -p "say ok"` with only a subscription login. Fail loudly if it asks for an API key. Read the changelog for a non-bare flag.
5. Remote login with no token handling. On the host over SSH, run `claude` and `/login` inside the app's own terminal tab. Confirm the paste-code flow works and that the app never sees more than terminal bytes. Do the same for `codex login --device-auth`.
6. Codex app-server over stdio: `account/read`, `account/rateLimits/read`, `account/rateLimits/updated`, `thread/resume`.
7. License hygiene. Create the dependency list and the Acknowledgements screen now. Decide on CodeEditSourceEditor only after the 2 unlicensed dependencies are answered.
8. Migration without Conductor's database: rebuild the workspace list from `git worktree list --porcelain` plus `~/.claude/projects/` session files.
9. Write the 2 vendor questions (Anthropic sales, OpenAI interest form) now. The answers take weeks.

---

## 6. Sources

Anthropic (VERIFIED today unless marked):

- Legal and compliance: https://code.claude.com/docs/en/legal-and-compliance
- Wayback captures of that page used for the timeline: 18 Feb, 1 Apr, 13 Apr, 16 Aug, 30 Aug, 18 Oct 2026, for example https://web.archive.org/web/20260218171531/https://code.claude.com/docs/en/legal-and-compliance
- Consumer Terms: https://www.anthropic.com/legal/consumer-terms
- Commercial Terms: https://www.anthropic.com/legal/commercial-terms
- Usage Policy: https://www.anthropic.com/legal/aup (old version: https://web.archive.org/web/20261001070215/https://www.anthropic.com/legal/aup)
- Trademark Guidelines: https://www.anthropic.com/legal/trademark-guidelines
- Authentication (multiple accounts, credential storage, setup-token): https://code.claude.com/docs/en/authentication
- Headless and bare mode: https://code.claude.com/docs/en/headless
- Statusline `rate_limits`: https://code.claude.com/docs/en/statusline
- Costs and `/usage`: https://code.claude.com/docs/en/costs
- Agent SDK overview (login note, branding, license): https://code.claude.com/docs/en/agent-sdk/overview
- Agent SDK TypeScript reference (`SDKRateLimitEvent`, `SDKUsageReport`): https://code.claude.com/docs/en/agent-sdk/typescript
- CLI reference (`claude auth status`, `setup-token`): https://code.claude.com/docs/en/cli-reference
- Desktop (SSH sessions) and Remote Control: https://code.claude.com/docs/en/desktop , https://code.claude.com/docs/en/remote-control
- Support, Agent SDK with your plan: https://support.claude.com/en/articles/15036540-use-the-claude-agent-sdk-with-your-claude-plan
- Support, monthly API credits: https://support.claude.com/en/articles/17154008-monthly-api-credits-for-max-ultra-and-team-plans and https://platform.claude.com/docs/en/about-claude/api-credits-for-subscribers
- Support, Claude Code with Pro, Max or Ultra: https://support.claude.com/en/articles/11145838-using-claude-code-with-your-pro-or-max-plan
- Support, Ultra plan: https://support.claude.com/en/articles/17728952-what-is-the-ultra-plan
- Support, phone verification (3 accounts): https://support.claude.com/en/articles/8287232-verify-your-phone-number
- Staff posts of 18 Feb 2026: https://x.com/trq212/status/2024230184287949207 and https://x.com/trq212/status/2024212378402095389 (read through the public embed endpoint)
- Licenses: https://github.com/anthropics/claude-code/blob/main/LICENSE.md , https://github.com/anthropics/claude-agent-sdk-typescript
- Press, UNVERIFIED: https://www.theregister.com/2026/02/20/anthropic_clarifies_ban_third_party_claude_access , https://piunikaweb.com/2026/02/19/anthropic-claude-max-ban-agent-sdk-clarification/ , https://www.infoworld.com/article/4154435/anthropic-cuts-openclaw-access-from-claude-subscriptions-offers-credits-to-ease-transition.html , https://metricnexus.ai/blog/anthropic-banning-multiple-claude-accounts

OpenAI:

- Codex authentication: https://learn.chatgpt.com/docs/auth (redirect from https://developers.openai.com/codex/auth)
- Codex app-server: https://learn.chatgpt.com/docs/app-server
- Codex SDK, open source, remote connections: https://learn.chatgpt.com/docs/codex-sdk , https://learn.chatgpt.com/docs/open-source , https://learn.chatgpt.com/docs/remote-connections
- Sign in with ChatGPT (user doc and partner list): https://learn.chatgpt.com/docs/sign-in-with-chatgpt
- Sign in with ChatGPT developer docs: https://developers.openai.com/siwc and https://developers.openai.com/siwc/llms-full.txt
- Terms of Use (archive 9 Nov 2026): https://web.archive.org/web/20261109200011/https://openai.com/policies/terms-of-use/
- Brand guidelines (archive 21 Oct 2026): https://web.archive.org/web/20261021174919/https://openai.com/brand/
- Codex repo and license: https://github.com/openai/codex
- Help article, not readable (403), UNVERIFIED: https://help.openai.com/en/articles/20001542-using-your-chatgpt-plan-in-other-apps-and-sites

Conductor:

- Terms: https://www.conductor.build/terms
- Docs: https://www.conductor.build/docs/guides/providers , https://www.conductor.build/docs/faq , https://www.conductor.build/docs/cloud/getting-started , https://www.conductor.build/docs/cloud/faq , https://www.conductor.build/docs/reference/privacy
- Home page and brand kit: https://www.conductor.build/ , https://www.conductor.build/brandkit
- 17 U.S.C. 102(b): https://www.law.cornell.edu/uscode/text/17/102

Other products:

- Zed external agents: https://zed.dev/docs/ai/external-agents
- Zed license check script: https://github.com/zed-industries/zed/blob/main/script/check-licenses
- ACP adapter: https://github.com/agentclientprotocol/claude-agent-acp
- Paseo: https://github.com/getpaseo/paseo (files `LICENSE`, `plugins/claude-usage-source/server/usage.ts`, `packages/server/src/server/agent/providers/claude/query.ts`)

Licenses (GitHub API and license files, VERIFIED): https://github.com/migueldeicaza/SwiftTerm , https://github.com/ghostty-org/ghostty , https://github.com/CodeEditApp/CodeEditSourceEditor , https://github.com/CodeEditApp/CodeEditTextView , https://github.com/CodeEditApp/CodeEditLanguages , https://github.com/CodeEditApp/CodeEditSymbols , https://github.com/simonbs/Runestone , https://github.com/tree-sitter/tree-sitter , https://github.com/zed-industries/zed , https://github.com/microsoft/vscode , https://github.com/microsoft/vscode/wiki/Differences-between-the-repository-and-Visual-Studio-Code , https://code.visualstudio.com/docs/supporting/faq , https://github.com/eclipse-openvsx/openvsx , https://github.com/mutagen-io/mutagen/blob/master/LICENSE , https://github.com/tmux/tmux , https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE , https://github.com/groue/GRDB.swift , https://github.com/alacritty/alacritty , https://github.com/xtermjs/xterm.js , https://github.com/tailscale/tailscale , https://github.com/tailscale/libtailscale

Tailscale: https://tailscale.com/pricing , https://tailscale.com/terms

Apple:

- App Review Guidelines: https://developer.apple.com/app-store/review/guidelines/
- TestFlight: https://developer.apple.com/testflight/
- Notarization: https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- macOS Tahoe 26 license: https://www.apple.com/legal/sla/docs/macOSTahoe.pdf
