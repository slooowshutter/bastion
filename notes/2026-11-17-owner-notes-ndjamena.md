# Notes of the owner, 17 Nov 2026 (ndjamena)

Word for word, as PLAN.md section 7 asks. The numbers go on from `2026-11-16-owner-notes-berlin.md` (note 82 is the last there).

## Note 83: a plan to move the testing UI into the Swift app

> the branch is being resolved and then merged but we need at one point to transfert everything from the current testing ui webapp to swift and need to make a plan for it
>
> i would suggest an order
> make a design system and if env is dev htne can have specific dev features maybe even a role base permission with role an dpermission in two ltables or flags?
>
> then the base app when you open, onboarding, and then each panel one by one.
> we will probably have to make multipel varaiotn for each card.
>  ew can start showing the user one tab in it  then other things are added and it just works like tabs we cna have showrt onbording that would fil the user's screen with more windows and feature demo dugin the onboardin g
> then we need to have all tabs designed so we cna compare them layout and stuff and then. but im thinking some to al most lal those card weould have been shown in onbarding so maybe we do it differently?

Answer: the plan is `docs/SWIFT-PORT.md`. His order is kept, with a step 0 before it (freeze the web reference; its branch, `da-nang-v1/app-design-web-setup`, is PR #61, merged into main on 17 Nov). Proposed: variations are made in the web only and Swift builds the picked one; a Debug build with a Dev menu and one list of flags, and no roles until a second person uses the app; the onboarding is a real setup, then a tour that starts with one tab and adds a panel at each step; each panel card adds its own step to the tour, so there is no separate pass to design every tab first. Open points are in section 6 of the plan.

## Note 84: the branch is PR #61

> this one

With a screenshot of the da-nang workspace: PR #61, "Ready to merge".

Answer: PR #61 was already merged into main (17 Nov, 00:56 UTC). This workspace now starts from that main, and the plan's step 0 marks the merge as done.
