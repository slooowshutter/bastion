# Owner notes, continue by itself at the limit reset, from 25 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered cr-1, so that they do not collide with the notes of other workspaces.

## cr-1, 25 Nov 2026: build to-do 23

> work on Continue by itself at the limit reset (23) let's imlpleemtn it

Answer: built as CONTRACTS-6.md 9.4, with the defaults of `docs/TODO.md` 23.6 (on by default, every window including the weekly one, queued messages after the turn that ended at the limit, one chat every 30 seconds).

## cr-2, 25 Nov 2026: Codex too, the setting, and a switch on the limit card

> Okay, that's awesome. And do you know if the limits work both with Codex and Claude? And I also this should be like a setting inside the app, inside the settings of by defaultBut also maybe you know when we showed a card that there's the limits and everything to the user inside the chat. We should have a button that says like, you know that should be always toggled on or off, which is like automatically start whenever the rate limit is due or like, you know the time. You know what I mean?

Answer: Codex goes through the same rules (its reset comes from `account/rateLimits/updated`), now proved by a test with a fake Codex. The setting was already in Settings → Account, "Continue after a reset", on by default. The limit card of a chat now has the switch "Go on by itself", always shown, on or off; it changes that chat only and wins over the setting (CONTRACTS-6.md 9.4 rules 1 and 7). The iPhone has no limit card yet.

## cr-3, 25 Nov 2026: the time in the switch

> 'go on by itself at 3:41' isnted

Answer: read "isnted" as "instead". The switch now says "Go on by itself at 3:41 PM", and the line above it no longer has the sentence "It goes on by itself at 3:41 PM." (CONTRACTS-6.md 9.4 rule 7).

## cr-4, 25 Nov 2026: the words of the switch

> actually 'automatically restart at'

Answer: the switch now says "Automatically restart at 3:41 PM", and "Automatically restart" when the time of the reset is not known.
