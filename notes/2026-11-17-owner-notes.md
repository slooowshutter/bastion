# Notes of the owner, 17 Nov 2026

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-15-owner-notes.md` (note 66 is the last there).

## Note 67: Franprix images on grocery suggestions (idea only, no build)

> Marc, 17 Nov 2026, paraphrased, not a word-for-word transcript. When the Bastion agent recommends groceries, it should first try to find each product's image on the Franprix website (franprix.fr, the French supermarket chain he shops at in Paris) and show that image with the suggestion, before suggesting the item. If no Franprix image or product can be found, say so, or suggest an item that is available at Franprix instead. Do not invent images. Open: how to search Franprix (site search or product pages; no official public API is assumed), whether the image URLs can be hotlinked or need caching, what to do when an item is out of stock or missing, matching a generic grocery item to a specific Franprix product, and respecting the site's terms. Do not reuse a vendor login (PLAN.md section 6). Idea only. Do not build.

Answer: added as `docs/TODO.md` section 38, after section 37 ("Still to do for this list"). The agent looks for a Franprix image first and shows it with the suggestion, before the item. If nothing is found, it says so or names an item that is available at Franprix. It does not invent an image. Search, hotlink or cache, stock, matching a generic item to one product, and the site's terms are left open. No vendor login is reused (PLAN.md section 6). Sections 39 and 40 point here. Idea only, not started. "Still to do for this list" stays section 37.

## Note 68: feedback as a tool of the agent (idea only, no build)

> Marc, 17 Nov 2026, paraphrased, not a word-for-word transcript. Add feedback as a tool of the Bastion agent. The agent gets a feedback tool so he can rate, correct, or reject its suggestions (for example a grocery suggestion), and the agent can record that feedback and use it in later suggestions. Open: where the feedback is stored and how it is reused (memory or preferences), what the UI looks like on Mac and iPhone (thumbs, a short note), whether the agent can ask for feedback itself, and privacy. Idea only. Do not build.

Answer: added as `docs/TODO.md` section 39, after section 38. A feedback tool on the Bastion agent. The owner rates, corrects or rejects a suggestion. The agent records it and uses it later. Storage (the memory of section 32, or preferences), the Mac and iPhone UI, whether the agent may ask, and privacy are left open. The history is on the dashboard of section 40. One sentence in section 32 points here. Idea only, not started. "Still to do for this list" stays section 37.

## Note 69: a user dashboard for feedback and grocery suggestions (idea only, no build)

> Marc, 17 Nov 2026, paraphrased, not a word-for-word transcript. He wants the feedback and the grocery suggestions visible in a user dashboard in the Bastion app, on the Mac and on the iPhone. One place shows the feedback he gave the agent (history, ratings, corrections) and the grocery suggestions with their Franprix images and status (found or not found). Open: what the dashboard shows first, whether he can edit or delete feedback there, and where it sits in the app's navigation. Idea only. Do not build.

Answer: added as `docs/TODO.md` section 40, after section 39. One dashboard on the Mac and the iPhone: feedback history, ratings and corrections (39), and grocery suggestions with the Franprix image and a found or not found status (38). No invented image. It points at the devices page (section 3), the Pit wall (section 5), "Needs you" (section 30) and the tweet library (section 36). What shows first, edit or delete, and the place in the navigation are left open. One sentence in 3.1, in section 5, in section 30 and in 36.4 points here. Idea only, not started. "Still to do for this list" stays section 37.
