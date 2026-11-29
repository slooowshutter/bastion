# The Vault: where each key comes from

Every built-in key of the Vault has a small **How** before its controls. It opens,
under the row, the steps to get that key, and each step links to the exact page.

When you add a built-in key, give it its steps in `VaultRow.guide`
(`VaultFeed.swift`), with the same care:

- **Link the page that makes the key, never a home page.** ElevenLabs:
  `https://elevenlabs.io/app/developers/api-keys`, not `elevenlabs.io`. Open the
  link signed in and check where it lands before you ship it.
- **Name the buttons as the site writes them**, in bold: **Create Key**,
  **Restrict Key**, **Set up**. Read them off the page; a site renames them.
- **Say which permissions the key needs**, and only those (the endpoints the
  engine calls with it).
- A link opens through `VaultFeed.open`: `https` only, in the browser.

## The sites

| Key | Direct link | Checked |
|---|---|---|
| ElevenLabs | `https://elevenlabs.io/app/developers/api-keys` (Create Key; Restrict Key with ElevenAgents Write, Voices Read) | 27 Nov 2026 |
| X Client ID | `https://console.x.com` | 27 Nov 2026 |

**X has no deeper link.** Every page of the console sits under the owner's
account number (`console.x.com/accounts/<id>/apps`), which Bastion does not know
before the sign-in, and `console.x.com/apps` or `/billing/credits` without it
lands on the dashboard or a 404. So the X steps link `console.x.com` and name each
click from there: **Apps**, **Create app**, **User authentication settings** →
**Set up**, **Keys & Tokens**, **Credits** → **Buy credits**, **Manage spend cap**.
The Ideas page's X setup (`Dashboard/X/DashboardXSetup.swift`) says the same.
