# Owner notes, the database browser and the `.env` view, from 22 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered db-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 12; what is built first is `CONTRACTS-13.md`.

## db-1, 22 Nov 2026: is the database screen in the app?

> Hey so you know inside the testflight you have like a database icon and also a home icon. Under database icon you know you can read all the environment and stuff like this. This is only I think in testflight. Is it available also inside the main app? Or is it not? Like in the main app, I mean running on the  I don't think it is but is there some of the features that you developed or do we need to build everything for that?

Answer: the screen is the Data area of the web reference (`testing-ui`), with made-up data. Nothing of it is in the Mac app, the iPhone app or the engine; it is to-do 12.

## db-2, 22 Nov 2026: where the phone's data lives, and how voice ideas are stored

> Yes, sorry, I meant in testflight when I used the app to quickly, the app from TestFlight. Is also  de main app like where is the data that is running directly inside the mobile app? TestFlight right now located? Is it directly inside the main app or the computer?  14-inch MacBook Air home? And then when I do, for example the live the live voice agent and I create some LEDs and some thoughts are created. How Do we actually store them? What are they storing? Database? Because I see them as IDs, you know, they have an extracted by the Agent how are there

Answer: the phone keeps nothing for long; it shows the host engine on charlot. A voice idea is saved by the agent's `save_idea` tool (title, body, summary written by the agent, the transcript added by the phone, a random UUID as its ID) into the table `idea` of charlot's `bastion.db`; an idea that cannot be sent waits in the phone's `ideas-pending.json` (CONTRACTS-10.md).

## db-3, 22 Nov 2026: the web has more than the app; which to build first; the web server does not start

> Yeah, yeah, I understand . I was more talking about like do you know the the database icon on the testing UI  let me go on it You know the's a database icon and on the when I click on it I can see my database, you know. We don't have this feature available in Setup app, right? Even though what I was saying is that This many features available in testing UI that are not available through the app or through the iPhone app. The question is how much? And which one should we focus maybe on? Which one like what do you think? Because I've been working on the testing UI while the app, everything was built by other agents in the background for a week. And so on. I was working on testing UI. On the other side so I could like see the UI and start building like the app itself and the features. And there's many of them that are inside the testing UI and not inside the app itself. You know what I mean? Also I have those logs. I tried to create a, to start a server but I was not able. Can you try to tell me? Don't start a server, just tell me how can I fix it? And then answer the rest of my question. Thank you.

(With it, a terminal log: `pnpm run dev` in `testing-ui` failed with `next: command not found` and "node_modules missing".)

Answer: run `npm ci` in `testing-ui` (it has a `package-lock.json`), then `npm run dev`. Only in the web: the Data area, the `.env` view, the Dashboard's Habits and Memory, part of Machines. Proposed order: the `.env` view, then the Data area for Postgres only, read only.

## db-4, 22 Nov 2026: the eighteen pages

> Um, for the web feature you said data area  eighteen pages for SQL. Can you tell me which, why do we need it so many pages in List me all the eighteen pages for SQL? Just so I can know which one they are.Yeah, yeah, I know the iPhone app is something else. That's the, that's a later problem. I'm just curious about the the app versus the testing UI right now.

Answer: three shared pages (home, with the agents, settings), three for SQL (rows, structure, console), and twelve for the other stores (warehouse 2, Redis 3, files 2, documents 2, search 1, vectors 2).

## db-5, 22 Nov 2026: how many queries, and the fear of loading the database

> Also I'm wondering you know when we use the, when we have like, you know, the environment where the database, once we click on it, what type of queries do we run? Because we might want to run I think the table names, stuff like this. There's a couple of things that we have. Let me see if I click on the Postgres. Maybe the, I don't know, the table, the keys, the views and everything. I want to know also how many SQL commands would we run for every time for this. And same for the S3. When we go on it and all that stuff. O so I think we have an option to edit some some some data, do we? On the app to which he writes more SQL, right? I mean it'll be confused by all the stuff to be honest. I'm a bit scared same for all other sourcesCause one thing also I don't want to overload database by running many queries just to see them, you know, to cleanside the app. I don't know.

Answer: opening a database and a table is two queries (the catalog once, then 200 rows); S3 is one listing per folder; Redis is the heavy one. Proposed: read only everywhere in the first version.

## db-6, 22 Nov 2026: suggest, never run before a click; Redis waits for Run

> Okay so it doesn't cost that much. That's good. I like that So what do you mean by the rope and all shows twelve ordered that point to this row? Can you please re-explain this? Yeah, for the image thumbnail I agree also. I only need the one on the screen. Yes, I think for release then we should just tell the user like suggest things, let them think but we don't run anything before they do.Oh, so yeah, the rest I think the the rest is fine S3 is fine. Redis is the one that we not going to propose. We're just going to let the user do whatever they want. But they have to click run or execute or whatever.

Answer: written into `docs/TODO.md` 12.2, 12.5 and 12.6: thumbnails only for the rows on screen; nothing runs before a click; Redis reads nothing until Run.

## db-7, 22 Nov 2026: no "rows that point here"

> Oh, yeah, let's not, let's not ruin those queries. Let's fine. Totally fine. We don't need to run those queries. I mean I think yeah. We'll see later if, now I don't think we need.

Answer: the row panel shows the row's own values only; the linked rows moved to `docs/TODO.md` 12.10.

## db-8, 22 Nov 2026: status, and "left out"

> Do we need to build anything or do we need to do anything? I, I have ten twenty workspace that I work on at the same time. It's very hard to me for like remembering myself to history what we're working on. So can you give me some status? Do we need to build anything right now?Also, what is the meaning of left out?

Answer: only the doc changes were made; nothing was built. "Left out" is `docs/TODO.md` 12.10, the features chosen not to build, each with its reason.

## db-9, 22 Nov 2026: build it soon

> Well, we talked, we did talk about all the database stuff, right? So technically we might need to implement it inside the app right now. I mean not now now, but we'll need to implement it soon because I don't think we can have my database inside the app, right? I don't think you have the feature yet. Do we?

Answer: right, nothing exists yet. Proposed: a contract and six cards, Postgres read only first, with `tokio-postgres` as a new dependency.

## db-10, 22 Nov 2026: tokio-postgres yes, SQLite files too, write the contract and the cards

> yeap exactly! sure let's use tokio postgres And what should we test exactly with? I don't understand why should we test? I mean we can test with the local database. We should potentially also list the SQL Lite database because those are files. So we might even be able to just list those files if they are in the project so we can query them But yeah, you go let's try the contract and the cards

Answer: `CONTRACTS-13.md` and the cards E1301 to E1303 and A1301 to A1303. SQLite files of the workspace are found and opened read only. The automated tests start a throwaway Postgres in a temp folder on the gate's Mac; the first real try is the owner's local database. Decision 8 waits for the owner: two crates under the Unicode 3.0 license come with `tokio-postgres` and would ship in the engine.

## db-11, 22 Nov 2026: the license notice is fine; the Inspector pages

> What do you mean, what do you mean by ask that the notice is skipped? I I don't understand what I have to, what is this? We need to add them inside the license? Is that right? If that's only that, that's totally fine. We can add them Oh each web database has five versions. Let me check themOnestly, I like the inspector. This is the best one. Yeah this really is the best one. let's do it!

Answer: yes, keeping the notice means listing the two crates and their license in `LICENSES.md`; decision 8 of `CONTRACTS-13.md` is approved. Inspector is the home's variant d and the rows' variant e; both are now the pick in `CONTRACTS-13.md` 5.2 and card A1302. Structure and console have no Inspector variant and keep variant a.
