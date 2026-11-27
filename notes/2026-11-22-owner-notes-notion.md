# Owner notes, the Notion look of testing-ui, from 22 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered notion-1, so that they do not collide with the notes of other workspaces. The earlier messages of this chat were about the Notion theme, layout and Home of testing-ui; they were built there, not written in `docs/TODO.md`.

## notion-1, 22 Nov 2026: the favicon as the project's icon, and a grid sorted favicon, SVG, PNG (idea only, no build)

> Um, also you know, I really like the icons. But you know in conductor we have like the settings and then we have each project is synchronized with conductor and then you can go on it and change some stuff like the the branch that we use remote, the icon. It would be nice that we automatically add, if they have a favicon, we automatically load the favicon as an image of the project. And then inside the settings of this project we should have, I don't know if we should add this inside the to-do MDO do it now. I think probably to do.md. And I think we have something similar already added. But we should have when we want to change the image, we should be able to load AWS VG image favicon from the app and sort them by first favicon icon and then SVG and then PNG. So we can choose, we can swap the image of the project to be one of those easily

Answer: `docs/TODO.md` section 50 had most of it (icons found in the project's files, an "Icon" page in the project settings, a project list in the settings window). New in 50.1: the favicon now wins over an app icon, and the grid is grouped Favicons, then SVG, then PNG, then the other types, with one click to swap. "AWS VG" is read as "an SVG", to confirm.

## notion-2, 23 Nov 2026: the project's settings as a tab of the right panel (built in testing-ui)

> Can you add also that this should be a workspace presets settings so you know how inside each workspace on conductor. We have to go in settings of the app, go on settings of the project and then modify stuff. Here you know the top right where we have like all the files and the change and and all the stuff like this. We should have a new thing which is settings. It's settings of the project, of the repo where you can change all the settings. This is super simple, you know. This is super like basic Can we just do it now? Can you add this as a to the general UI in all the style? Match everything. Just make it the new tab on the top right panel

Answer: `docs/TODO.md` 50.2, and built in testing-ui the same day: a Settings tab (a gear) after Changes, Files, Checks and Search, with the project's settings, shared with Settings → Projects.

## notion-3, 23 Nov 2026: the Machines load chart over a day, a week, a month (built in testing-ui)

> One things  the machine tab we should have also more ambitious, more weeks.  Stuff like this, like you know change the week, the month, or the data. So we can see the data over time. You know different granularitys. Like a day, time filter

> the screenshot was probably olde version but you get it

Answer: built in testing-ui, Classic and Notion layouts: Hour, Day, Week and Month (a point every 5 minutes, hour, 3 hours, day), arrows back through earlier periods up to 90 days, the average as the big number, and the peak, the memory and the time asleep under the chart (`dashboard/pages/machines.data.ts` `loadHistory`).

## notion-4, 23 Nov 2026: how often to read the metrics (question, no build)

> how often should we ping/get the metrics?

Answer: read every 5 seconds on each Mac (Activity Monitor's default), keep three tiers (5 s for an hour, 1 min for 7 days, 1 hour for 90 days, each with its mean and its peak), and send them to another device only while it shows them.

Then, on seeing it:

> Yes, I think there should probably be tabs  inside. And everything should be much more compact because this is a tiny window so we should be displaying much more information I'm sorry that's not ok.

Answer: rebuilt the same day, one setting per line in three tabs (General, Scripts, Icon), with the icon picker; `docs/TODO.md` 50.2, point 3.

## notion-5, 23 Nov 2026: minutes always, every reading only around spikes, all of it in Settings, and show links (built in testing-ui)

> You would be used as   reroot  store the aggregate data at the minute level. And then but then we would also store some of the data at the second level or at like at the five second level or like whatever level we choose. This is to detail the kept for in our stuff should be putting as a settings inside the settings of the app, of course. And you should have a setting and you should send me screenshot of that. That makes exactly where it is on the app. By the way, every board in the app should have like a link so we can, I can click after the development of it and it opens me the right panel, the right thing highlighted, you know, so I can see as animation. Maybe for development or something like that. It would be great if you can write it down, make this easier also. Like make another version do this on the same conversation here. And then you try to make it. And then like this also that all the other conversation will know about it next time And so yeah it would be used at the, so we would keep the data. So I agree maybe that would be worth. You could then if we keep for one hour the data since at the second I mean there would be some time that is duplicated. But I want what I want to do because the second the minute so I want I want average at the minute level which technically I guess this is stupid to require for one hour. But what I was thinking is that is because I want to store the second at the reverse the minute is going to have the second exactly in there. Like the five seconds because we pull every five seconds or whatever we set in the settings. And then we only do it for outliers. So we do some like some classic outlier detection even be a setting inside the fucking app. This app needs to have all the settings. Maybe it can be a settings inside the app. And then the outlier detection when it detects some stuff it logs more often like spikes and stuff like this. So moment where like there's a lot of like variability or I don't know. You know all that kind of thing. But by default yeah I want to do five seconds ping. I don't know if there's a point of keeping the data for some time. Maybe for this exactly for the outlier detection. I don't know. Maybe, maybe not. You tell me. And then after that we keep the data at the minute level or the second level if it was part of it outlier or some a lot of variation. If the data was still and doesn't change, doesn't move then fuck it, we keep it at the minute level. What about this? What about the everything, the metric, the you were saying one megabyte per mic. What about now?

Answer: `docs/TODO.md` 3.9 (replaces the hourly level of notion-4). Read every 5 s; keep every reading for 1 hour (the Hour chart and the spike finder need it), each minute's mean and peak for 90 days, and every reading of a spike minute with the minute before and after. Spikes: robust z-score over 3.5, a minute that swings 3 times its usual range, or the processor at 90%. About 8 MB on each Mac with the defaults (47 MB if every reading were kept 90 days). Built in testing-ui: Settings, Machines, "Load history" (five settings and the live size), and show links (`?show=`, `testing-ui/README.md`), also kept as a memory for later chats. "reroot" is read as "we would use it to store", to confirm.

## notion-6, 23 Nov 2026: important mail on the Overview, to reply, label, archive, read (built in testing-ui)

> can you add important emails or the ones i should read everyday as list from post imoratnt then i could reply/classify arvhive read idk something nice pls add this in the overview

Answer: built in testing-ui, Overview of the Notion layout, under Needs you: a Mail block with two lists. Important: the mail that waits on the owner, most important first, each with why it is there ("Waits on you", "Blocks a release", "Customer"…) and a one-line gist by the agent. Every day: the digests read each morning (Stripe, PostHog, Sentry, Vercel, the agenda, a newsletter), the subject beside the sender and the gist under it. Each row opens in place with the whole mail; Reply opens the agent's draft (⌘↩ sends, then archives); the label menu sets Blend, FitFight, Bastion, Money, Admin or Personal, or moves it to the other list or to "Not important"; Archive with "Undo the last"; read or unread; "Mark all read". Fake mail, no Gmail connection. "from post imoratnt" is read as "from most important", to confirm. `testing-ui/app/notion-layout/mail.tsx`, `node testing-ui/tests/dashboard/overview-mail.mjs`.

Then, the same day:

> remove emails

Answer: removed. The Mail block, its file and its test are gone; the Overview is as it was before notion-6.

On 24 Nov, on the compact version:

> that's great im sure we can add couple more though

Answer: two more tabs, Agent (model, effort, project prompt, when a chat is done, paths to ask before editing) and Environment (the project's variables), and two rows in Scripts (check command, preview path); `docs/TODO.md` 50.2, point 3.
