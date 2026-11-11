# The home Mac: what the owner does by hand

Date: 11 Nov 2026. For steps I2 and I3 of `IMPLEMENTATION.md` section 9. Written by the lead, as note 37 asks: one list, in the order you do it, so that you do it in one sitting.

Time: about 30 minutes at the home Mac (parts A and B), then about 20 minutes of logins (part D), then the drills of part E, of which one takes an hour of waiting.

Everything else is done by the lead: the build, the deploy, the device token, the host record of the app, the measurements and the report. No line of this list was tried on the home Mac: the lead has never seen that machine.

## A. At the home Mac, in its desktop session

Sit at the home Mac, or use Screen Sharing. Stay logged in to the desktop at the end: the engine is a LaunchAgent of that session.

| # | Do this | The lead checks after |
|---|---|---|
| A1 | Log in to the desktop with your normal user. In Terminal: `whoami`. It must print the same name as on the laptop (`whoami` there) | `ssh <home> whoami` |
| A2 | System Settings > your name > iCloud > Drive > switch **Desktop & Documents Folders** off. If macOS asks, keep a local copy. This is a hard rule: projects live in `~/Documents/Code` | `ssh <home> 'ls -d ~/Library/Mobile\ Documents/com~apple~CloudDocs/Documents'` finds nothing |
| A3 | System Settings > General > Sharing > switch **Remote Login** on, for your user | `ssh <home> true` |
| A4 | Open Tailscale and connect it, in the same tailnet as the laptop. Then on https://login.tailscale.com/admin/machines : the home Mac > "..." > **Disable key expiry** | `tailscale status` on the laptop shows the home Mac with no expiry |
| A5 | In Terminal: `sudo mkdir -p /opt/pitwall /opt/pitwall-test && sudo chown $USER /opt/pitwall /opt/pitwall-test` | `ssh <home> 'stat -f %Su /opt/pitwall /opt/pitwall-test'` prints your name two times |
| A6 | In Terminal: `sudo pmset -c sleep 0 disksleep 0 && sudo pmset -a autorestart 1 womp 1` (no sleep on power, start again after a power cut) | `ssh <home> pmset -g` |
| A7 | In Terminal: `fdesetup status`. If it says "FileVault is Off": System Settings > Privacy & Security > FileVault > Turn On, and keep the recovery key | `ssh <home> fdesetup status` |
| A8 | If the home Mac is a MacBook that stays closed: it needs power and an external display or a dummy HDMI plug. Tell the lead which it is | `pmset -g` and a drill of part E |
| A9 | Check that these start in Terminal there: `claude --version`, `codex --version`, `gh --version`, `git --version`. Install what is missing, as on the laptop | `ssh <home> 'zsh -lic "claude --version; codex --version; gh --version"'` |

## B. At the laptop

| # | Do this | The lead checks after |
|---|---|---|
| B1 | Connect Tailscale. Leave NordVPN **on** at first: the lead tests two routes around it (ARCHITECTURE.md section 11). If the lead reports that both fail, disconnect NordVPN | `tailscale status --json` says `Running` |
| B2 | Make SSH work with no password: `ssh-copy-id <home>` (it asks for the password of the home Mac one time), then `ssh <home> true` must print nothing | The same command |
| B3 | Tell the lead: the SSH name of the home Mac (what you typed for `<home>`), and "go" | |

## C. The lead works (about 15 minutes, you can wait or leave)

The inspection of ARCHITECTURE.md section 13 (user name, disk, tools, iCloud, power), the deploy of the stable engine and the test engine, `pitwall doctor` on the host, a device token for the laptop, the host record of the app, and the first terminal on the home Mac. The lead says when part D can start.

One dialog can appear on the laptop in this part: the app stores the token of the home Mac in your Keychain. If macOS asks for your password, type it and choose **Always Allow**.

## D. Logins, in a Pitwall terminal on the home Mac

These must run inside a terminal of the engine, not in Terminal.app and not over SSH. A login made over SSH lands in a plaintext file, because the Keychain is locked there. In the Pitwall app on the laptop: "+" > the home Mac. Then in that tab:

| # | Do this | The lead checks after |
|---|---|---|
| D1 | The same Claude setup as on the laptop (account folders, settings, skills, plugins, memory). The simple way: say "copy my Claude setup" to the lead, and it copies `~/.claude` and `~/.claude-b` with `rsync` over SSH, without the login files. Or do it by hand | The folders exist on the home Mac |
| D2 | `claude`, then `/login`, for account a. Finish in the browser | No file `~/.claude/.credentials.json` on the home Mac. `claude -p hi` answers in an engine terminal |
| D3 | The same for account b, with the command that you use for it on the laptop (its own config folder) | The same, for `~/.claude-b` |
| D4 | `codex login` | `codex login status` |
| D5 | `gh auth login` (GitHub.com, HTTPS, browser) | `gh auth status` |

## E. The drills (I3)

The lead prepares each one and measures. You do the physical part.

| # | Do this | The lead checks after |
|---|---|---|
| E1 | In a Pitwall tab on the home Mac, type a few lines, press Shift+Enter in `claude`, paste a text, and use your dictation tool one time | You say if each one worked. The lead measures the key-to-echo delay itself |
| E2 | The lead starts a long build in a tab on the home Mac and says "close". Close the lid of the laptop for 1 hour. Open it | The screen is correct, and you can scroll back through the whole hour. This is the "done when" of part 1 |
| E3 | Restart the home Mac from its Apple menu. At its screen: unlock FileVault and log in. Note the time on a clock when you press Restart and when the desktop is back | The engine answers again with no other action. The time back is recorded |
| E4 | On the home Mac, in Terminal: `sudo fdesetup authrestart`. It asks for your password and restarts with no unlock screen | The engine answers again, with nobody at the home Mac. This is the remote unlock of test 4 |
| E5 | Only if the lead asks: switch NordVPN off, then on, on the laptop | The two routes of test 2 are recorded |

## What the lead needs back

1. The SSH name of the home Mac, and "go" (B3).
2. "Logins done" (after D).
3. For A8: MacBook or desktop Mac, and what display is on it.
4. One decision, not blocking: the Tailscale Personal plan is "only suitable for non-commercial use". Stay on it, or move to Standard.

## State of the home Mac on 11 Nov at 23:52

Written by the planning conversation, which checked each line over SSH from the laptop. The owner calls the home Mac "14" and the laptop "16".

| Item | State |
|---|---|
| SSH name of the 14 (B3) | `charlot-ts`, the Tailscale address 100.86.226.24. `ssh -o BatchMode=yes charlot-ts true` works. The name `charlot` in `~/.ssh/config` is a public address and does not answer |
| NordVPN on the 16 | Off. With it on, Tailscale sent packets to the 14 and got none back: its tunnel had 100.87.179.24 with a /10 mask and the default route |
| Tailscale | Both Macs logged in. A Tailscale ping answers in 32 ms, direct on the home network (192.168.1.x). Reach from another network is not tested. The health line of the 16 still says that it cannot reach the coordination server |
| A1, user name | `marclamy` on both |
| A2, iCloud "Desktop & Documents Folders" | Off, switched off by the owner at 23:49. `defaults read com.apple.finder FXICloudDriveDocuments` and `FXICloudDriveDesktop` both print 0. The check of row A2 is wrong: the folder `~/Library/Mobile Documents/com~apple~CloudDocs/Documents` still exists with the setting off |
| A3, Remote Login | On |
| A4, key expiry | Not disabled yet. The key of the 14 expires on 17 Apr 2027 |
| A5, folders | `/opt/pitwall` and `/opt/pitwall-test` exist and belong to `marclamy` |
| A6, power | `sleep 0`, `disksleep 0`, `womp 1`. `autorestart` is not listed: the 14 is a MacBook Pro (MacBookPro18,4) |
| A7, FileVault | Off, and the owner decided that it stays off (decision 10 of PLAN.md). Automatic login is not set, so after a restart the engine starts only when someone logs in. Drill E4 (`fdesetup authrestart`) does not apply |
| A8, lid | Open at 23:45, with the built-in display. The normal state is not known |
| A9, tools | Claude Code 2.1.322 (installed today), Codex 0.167.1 (a standalone install, updated today with `codex update`), gh 2.97.0, git 2.50.1, Node 22.23.2. 1.5 TB free |
| `sudo` on the 14 | Works with no password over SSH |
| Logins on the 14 | `gh`: logged in. Codex: logged in with ChatGPT. Claude: not logged in. `~/.claude` exists, `~/.claude-b` does not |

Still for the owner: the two Claude logins (part D), automatic login if he wants a restart with nobody there, key expiry (A4), and the drills of part E.
