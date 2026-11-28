# Bugs

The owner's bug list, from his tries of the app. His words are in quotes, as he wrote them; the rest says what was seen and what is known. Newest night last. When a bug is fixed, keep it here with its card and the date, so the list shows what was found and what came of it.

Started on 21 Nov 2026 from the planning chat's list (`caracas-v1/.context/test-findings.md`).

## Night of 20 to 21 Nov 2026

The owner's first night on the real engine: app and engine build 2e3c670c on this Mac (the 16), the same engine on the 14.

### 1. The app froze at first launch until the Keychain prompt was answered

What happened: the app read the Keychain on its main thread, so the whole app waited for the prompt.

State: **fixed** on 21 Nov (cards A976, A976b to A976d). Every token read and write now runs off the main thread, and the machine item says "Waiting for Keychain access" while a prompt is open.

### 2. After the 14 was updated, the app stayed disconnected until it was restarted

What happened: a host that answered "update required" was never tried again.

State: **fixed** on 21 Nov (card A977). Such a host is tried again every minute, and the machine's menu has "Connect again".

### 3. Settings > Machines showed the 14 as "Not connected" when its engine had answered "update required"

What should happen: the row says the machine needs an update, and offers the update.

State: **fixed** on 25 Nov (card A1702, CONTRACTS-17.md 2.4). The row says "Needs an update" with its reason line, keeps it while the app tries again every minute, and its menu starts with "Update…". The status bar's Machines menu and the iPhone's Machines sheet say the same.

### 4. Clone from GitHub on the 14 fails: "macOS asks on the screen of the host for access to this folder (Documents)", but nothing is asked

The owner: "doesnt really ask anything".

What was checked: the 14's projects live under `~/Documents/Code`, and its screen was unlocked. The engine at `/opt/pitwall/bin/pitwalld` is signed ad hoc, so each deploy gives it a new identity and the earlier Documents grant no longer covers it. macOS then refuses without asking.

Fix by hand on the 14: System Settings > Privacy & Security > Files and Folders (or Full Disk Access): allow `pitwalld`.

State: **fixed**. The engine is signed with one certificate since 23 Nov (`deploy/signing-keychain.sh`), so a Full Disk Access grant stays across deploys; and since 25 Nov (card E1701) a folder that macOS holds back fails in 5 s with what to allow, before any git call (CONTRACTS-17.md 2.2).

### 5. Clicking Clone gives no feedback

The owner, 01:11: "thing happens when i click clone i shoudl have status with what' shappenign feedback from the app! no neeed to fix it now just need to thiink and remember to work on it tmr".

What was seen: after the click the sheet stays as it was, the Clone button is greyed, and the only sign is the red line at the bottom. No progress, no step names.

What is wanted: the app says what it is doing at each step: asking the host, cloning, how far, done or why not.

State: **fixed** on 25 Nov (cards E1703, A1703, CONTRACTS-17.md 3.2 and 3.4), with the owner's go of 25 Nov (notes du-1 to du-5). A clone shows its steps live: checking, cloning with git's progress line, opening, each with its time; a failure says why on its step, with "Try again". A new workspace writes each step of its setup in its Setup terminal (card E1702, to-do 34).

### 6. In a narrow tab group, a tab's X cannot be reached

The owner, about 01:25: "here i cam't scroll horizontally and close that tab with the X".

What was seen: the left group held "Workspaces" and a terminal tab "marclamy@Mac-14:~". The terminal tab's title was cut, its X was hidden behind the "+", and the tab bar did not scroll sideways.

State: **fixed** on 21 Nov (cards A979, A979b). The tab bar scrolls sideways (trackpad, wheel, Shift+wheel), the tab in front is always wholly in view with its X, and fades show that more tabs lie beyond.

### 7. A workspace on the 14 shows "Loading…" in Changes and keeps the first prompt "Queued", with no reason

The owner, 01:13 to 01:20: "here why is it 'loading' what's the steps", "why message is queue", "damn us is bad" (the UX).

What was checked: four `git` commands the engine started in the workspace `jeddah` had been hanging for 11 to 56 seconds. The worktree's git folder is under `~/Documents/Code/cooking/.git/worktrees/`, so this is the same cause as bug 4. The commands hang instead of failing.

What should happen: the app says what it waits for ("Reading the workspace's changes on 14…", "The chat starts when the workspace is ready"), and after a few seconds it says why it is stuck and what to do. The engine puts a time limit on these git calls and reports the permission problem.

State: **fixed** on 25 Nov (cards E1701, A1701, CONTRACTS-17.md 2.2 and 2.3). The engine looks at the worktree and its git folder before the diff, the checkpoint and a Claude start, and fails in 5 s with the cause; Changes says "Reading the changes on <machine>…", then after 5 s how long and the likely cause; a queued prompt says why it waits.

### 8. A Claude chat on the 14 answers "Failed to authenticate: OAuth session expired and could not be refreshed", with nothing to click

The owner, 21 Nov 17:47: "it was working before and now it says failed to authenticate OAuth session expired, could not be refreshed. How do I fix this?"

What was seen: workspace `caracas` of project `ide`, "Runs on 14", chat "hello". The error is one grey line, "worked for 0s". The chat's account is `a` on the 14.

Cause: the Claude login of that account on the 14 has expired, and needs `/login` again on the 14.

What should happen: the app says which machine and which account must log in again, and offers a "Log in" button that opens that agent's login terminal on that machine (part 5 built that terminal).

State: **fixed** on 25 Nov by part 12 (card E1201, CONTRACTS-12.md 7): an expired login is a red error that names the machine and the account, with "Log in".
