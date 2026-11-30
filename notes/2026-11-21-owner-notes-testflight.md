# Owner notes, the iPhone app on TestFlight, from 21 Nov 2026

Word for word, as PLAN.md section 7 asks. Numbered tf-1, so that they do not collide with the notes of other workspaces.

## tf-1, 21 Nov 2026: the status of the iPhone app, and TestFlight

> Can you give me the status of the, you can feel free to use my browser. I'm connected on the Apple Store Connect already. I want to see the status of the app for IDE. And I want to see when it's going to be able to use because I really want to use it. Now really want to install it on my iPhone and start using it. So how can I put it on TestFlight? And when is it going to be ready, you think? If it's not already?

Answer (checked in his browser and on this Mac, 21 Nov): App Store Connect has no record for the app (it lists Mijote, FitFight, Lumelo Beta and My Calculator Vault only), so no build was ever uploaded. The developer portal has the App ID `com.marclamy.bastion`. The code is done for part 7 and tested in the Simulator only; the build still says `com.marclamy.bastion`, is signed ad hoc, has no team, no app icon in the bundle, and push off. This Mac has a valid Apple Distribution certificate for team `C92DPD8ME2` and Xcode looked signed in to one account (wrong: see tf-2). Needed: one small change (bundle ID, team, signing for the device only, the icon `design/brand/png/app-icon/bastion-app-icon-ios-1024.png`, the export flag, the push topic), the App Store Connect record (his click), the upload, then himself as internal tester. About 1 to 2 hours from his yes; internal testers need no review from Apple.

## tf-2, 21 Nov 2026: do it, the name Bastion everywhere, and everything else

> okay let's do it and pls name it everywhere 'bastion'

> do everything that is there to be done pls

Read as: the name that people see is Bastion everywhere (the App Store Connect record, TestFlight, the home screen, the texts of the iPhone app and of the Mac app); the code, programs, folders and the `bastion` command keep the name Bastion, (the code rename stays off, 17 Nov). Done: the App Store Connect record "Bastion IDE" (the name "Bastion" alone is taken on the App Store; the home screen shows "Bastion"), English (U.S.), SKU `bastion`, App ID `com.marclamy.bastion`; the internal TestFlight group "Marc" with automatic distribution, him as its tester; the iPhone app with the bundle ID `com.marclamy.bastion`, team `C92DPD8ME2`, automatic signing, the Bastion icon, push on (`aps-environment`, `BastionPush` YES), no export question; `apple/PhoneApp/testflight.sh` archives and uploads (an App Store Connect API key of the team, because Xcode on this Mac has no account signed in); the engine's push topic `com.marclamy.bastion`; the Mac app's visible name Bastion. Left for his own click: "Register" then "Download" of the key "Bastion push production" (Production, topic `com.marclamy.bastion`), prepared in his browser.

## tf-3, 21 Nov 2026: where the phone's first screen finds its code

> Okay, so I have the episodes. Add a scan the phone on your Mac or type with your Mac shows. What do I find all those information?

Read as: "I have the app. It says scan the code on your Mac or type what your Mac shows. Where do I find that?" Answer: in the Mac app, on the host "14" (the Mac "charlot", the only host that listens on the tailnet), the menu of the host chip in the header, "Add a phone…": the sheet shows the QR code, the host address and the code; the phone scans or types them, then "Allow" on the Mac. "This Mac" cannot take a phone: the role `local` has no tailnet listener (`bastiond.rs`).
