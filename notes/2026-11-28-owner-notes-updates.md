# Owner notes, the host updates itself, About, a snapshot per version, from 28 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered up-1, so that they do not collide with the notes of other workspaces. Background: docs/TODO.md section 13.

## up-1, 28 Nov 2026: simpler updates, About, snapshots, any version back

> jeesus i feel like i keep making workspaces to know how we make and need tom ake updates. another agent said i think that you just do it manually and through ssh. right? couldn't we do something more simple? like on pr but in low priority on the mac host ? as a full other server maybe a about at the top setting or closed to top when they click they see version and info about the app in machine they can see the version of the app and Yeah, and technically, before a user moves to the next, to the next exactly to the next of the data—sorry, to the next version, we should make a snapshot of all the data on the previous version and store it on the computer. Maybe we can just do it easily. I think for each one, we just duplicate it once so I can switch as much. And so this way, people can always, like, revert to, like, a previous version. And then I guess—I don't know if it's possible, but for example, version 100, I don't know if it's possible to revert to, like, version 12, for example, and then have all the data to match and everything, do you think? Especially if the data has been changed so much, I guess. But if we keep a good base, maybe that would stay, I don't know. Anyway, think about this. Let's just think about this, okay? Just work on this. Think about it, spend some time. And yeah, you can chat with your sub-agent to think more about this and explore more ideas and more parallels and more creative ways, I don't know, whatever. And yeah, and don't give verbose in your answer, please.So please,don't implement anything yet. For now, your goal and task is only to make a plan and create a list of all the things that I've talked about.
> I want one list that includes:
> 1. All the good things that you've implemented.
> 2. All the things that are okay but need some changes.
> 3. All the things that you haven't done well.
> That is it. I want you to make three lists.

Answer given: a plan only, nothing built. Each generation is the engine together with an APFS clone of `state/`. An updater on the 14 waits until nothing is running and does a trial start. If the trial fails, it rolls back by itself. About opens near the top of Settings. Going from v100 to v12 works only with v12's own data, and the newer data is set aside and comes back on a return to v100.

## up-2, 29 Nov 2026: the first answer was too long

> What?

Answer given: the same three lists in a few short lines.

## up-3, 29 Nov 2026: a release on GitHub

> or should we make new release on gh on new pr?

Answer given: yes, on each merge into `main`: GitHub builds and signs the engine, publishes a numbered release, the 14 downloads it and installs it when idle.

## up-4, 29 Nov 2026: time and cost of a build on GitHub

> how long would it take to build on github? and how fast/much it'd be vs on the m1mac at home charlot? would i need to pay for the gh compute? how much do i have?
>
> im gonna put the repo public
>
> i like this idea though

Answer given: the engine builds in 59 s on the 16 (measured), about 2 min on charlot, about 6 to 8 min on GitHub's 3-core M1. Free on a public repository. Warned that the whole history becomes public, and offered a gitleaks scan.

## up-5, 29 Nov 2026: the notes in public, gitleaks, secrets, main

> for the convos and the notes that's ok no? is ther ebig problem? sure you can add gitleaksand sure you can also use my browser and add the ids in the gh secrets
> yeah anyone can download form release. i think doing this when we merge on main with new relsease is the best way

## up-6, 29 Nov 2026: build it

> let's do it all now pls

## up-7, 29 Nov 2026: every Mac and TestFlight, TestFlight on main

> also when youre done make sure all macs (14, 16) have the lastest update and the testflight too! thanks! can you also make testflight rebuild or deploy when pushed to main thanks! feel free to use my browser, also im loggedin to apple dev if you need

## up-8, 29 Nov 2026: the versions

> oh yeah also the versioning i forgot i was just talking about the redeployment and how we update apps

> it's okay we'll see that too

## up-9, 29 Nov 2026: only the merge on main

> let's just do the merge on main with build + release + testflight no ned to think about versioning now

Built: part 24 (CONTRACTS-24.md). The copies of the data, going back and Settings → About wait.
