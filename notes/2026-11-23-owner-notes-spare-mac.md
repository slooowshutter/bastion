# Owner notes, spare Macs, from 23 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered sm-1, so that they do not collide with the notes of other workspaces. The answers are in `docs/TODO.md` section 80.

## Status on 23 Nov

**Done.** Section 80 of `docs/TODO.md`: first as a warm spare that the owner starts by hand (PR #105, merged), then rewritten after sm-2 with the order of the Macs, the takeover by itself with a witness, logins checked every hour, the return of charlot, and Exo.

**Not done.** Nothing is built. The Mac mini is not checked: SSH from the 16-inch was refused (no key).

**Decided by the assistant, to confirm by the owner.**

1. No copy of the logins: a copied Claude login is logged out when the other Mac renews it. Each spare logs in once and is checked every hour (80.6).
2. The takeover needs a witness, and a boss that is alone stops itself (80.7).
3. Exo: only as a model address (section 4), not for charlot and the Mac mini (80.10).

## sm-1, 23 Nov, sent twice in one message

> Hey, can you add inside to do that would be nice to add another Mac  another piece, another Computer, as we redundancy For example, I have another one that is in the U.S. much less powerful so I couldn't do as much but at least I could still save me. Um, How much work, how much would we need to do for this to work? Like would we need to do constant synchronization between both computers? Like all the database and everything? Or like how would that work? You think?


Answer: added as `docs/TODO.md` section 80 (PR #105). No sync of the database both ways: a one-way copy after each turn, and a takeover by the owner.

## sm-2, 23 Nov

> We do think about connecting everything like that? Do you think there we could be using those made the same way we have Exo you know with the thing with the mic that are connected in a, well it's Ethernet Thunderbolt for inference in LLM? We could have something like this for on-network technically. It's very similar. But I wonder if we integrate them to the app so that they could connect their stackies of I don't know if there's an interest actually or not. Maybe they connect OpenCode or something but technically they could run, they could have something that like work just like them. We can just install on your computers. You connect on Dell scale and boom on Dell scale tailscale and boom it works
>
> Yeah, with   is design there's not only terms states database files GitHub not GitHub but like command lines stuff like this. There's like tokens potentially authentication API keys projects workspaces. That's just data that's fine. You can just move it even if it's environment environment sensible. You can just send it. But like all the tokens authentication all the CLI all the stuff, you know, literally everything like so that if the computer if one computer dies the other just goes on, you know. And since it's on the same network like everything just goes on and just works out. You know what I mean? And like here available you say like shadow of lines six workspaces copy the yeah exactly. So that needs to be preventive like really, really preventive
>
> Exactly one   is back because it's a default because there's a computer is a marced as default. But then there's also maybe we can list the other computers by order so they is marked with a yeah then we can list by order and maybe the second should always take on and then if the second is live then  the third one has to take on. I don't know if we would do maybe settings. Maybe we could do different things like if for example multiple computers can always always stream the latest data. Or maybe we can do priority and only the next one in line has a backup. Is the backup I mean. We can give choice to the user in the settingsYes, 
>
> so when charlot comes  comes back it should do sync back, health checks and becomes the boss again
>
> what do you think?


Read as: "if the second is live" means "if the second is down too". "the thing with the mic" means the Macs that Exo links.

Answer: section 80 rewritten. Order of the Macs and the setting "Who keeps a copy" (80.4), everything travels except the logins, which each spare holds itself and Bastion checks every hour (80.6), the takeover by itself once a second device confirms (80.7), charlot takes back after its checks (80.8), and Exo (80.10).
