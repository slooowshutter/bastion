# Owner notes, security profiles, from 30 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered cy-1, so that they do not collide with the notes of other workspaces. The design is in `docs/TODO.md` section 103.3.1.

## cy-1, 30 Nov 2026: profiles for security, with the vendors' security models (idea only, no build)

> Hey, can you add inside the to-do that NGDM can propose also some profiles like security or something? Because, like, you know, we already talk about profile, which model, which tool, which permission do you give it. But then we also have, you know, like security agent like GPT-6, Cyber, or something like this. We should recommend those for building the security agent or the adversarial, or the adversarial model for security and stuff like that. Can you add this inside the to-do, please?

Answer: added as `docs/TODO.md` 103.3.1, a subsection of the profiles of 103, so no new number. "NGDM" is read as Bastion, which proposes the starter profiles of 103.3. Two new starter profiles: Security review (to defend) and Attacker (the attacker seat of 33.1). Each recommends the vendor's security model when the account has access: OpenAI's Daybreak (Blue, open to one person; Red with GPT-5.6 Cyber and GPT-6 Cyber, organizations only) and Anthropic's Cyber Verification Program (Defense, Red Team and Specialized Access, organizations). With no access, each runs on its fallback and says so. Checked on the web on 30 Nov. Idea only, not started.
