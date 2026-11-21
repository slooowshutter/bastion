# Owner notes, cloud providers, from 21 Nov 2026

Each message of the owner about the cloud providers, word for word. Numbered cloud-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 58.

## cloud-1, 21 Nov 2026: deploys and logs of the cloud providers, inside the app

> Been  also can you add inside the to-do that Anita we need to add the provider the cloud provider infrastructure logs because it would be nice for example that I see my Vercel status deployment and all that stuff, you know, inside the app directly. Can you add this inside the to-do.md?

Answer: section 58. The state of each deploy, its build log and the logs of the live app, for Vercel first (9 projects on the 16), then Supabase (16), then the others when a project uses them. Three levels: GitHub only with no new login, the provider's CLI already logged in on the host, then a token in the vault. Shown in the workspace (the deploy row of 35 and a chip in the bar of 41), in a deploy panel, and on a Deploys page in the Dashboard.
