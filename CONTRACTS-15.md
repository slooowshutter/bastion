# Pitwall: contract of part 15, ideas on the iPhone, version 2: an editor, photos, the share sheet and screenshots

Date: 23 Nov 2026, first version, by the lead of part 15. The owner's ask is `docs/TODO.md` 89.1, the owner's words in `notes/2026-11-23-owner-notes-ideas.md` (id-3). This file and `proto/pitwall/v1/pitwall.proto` (the block "part 15") are the contracts. They rank as `CONTRACTS.md` to `CONTRACTS-11.md` do, and every rule of those files still holds, except where a section below says it replaces one. Only the lead changes this file.

**Built on part 11.** Part 15 starts from the branch of part 11 (the voice agent, version 2), which changes the same files of the phone and the store. Part 11 merges into `develop` first.

**What it builds.** On the iPhone, an idea opens in an editor: a title, a body and photos, for a new idea and for one that charlot keeps already. Photos come from the library, from the screenshots or from the camera, and charlot keeps them with the idea. "Bastion" is in the share sheet of every app: a link, a text or images become an idea, with an optional note, sent by the extension itself when charlot answers in time, else kept on the phone. A screenshot taken in Bastion offers New idea, Add to an idea, or Share. The Ideas page of the Mac shows the photos and the link.

**Cards.** E1501 (engine: sections 2 and 3), A1501 (the iPhone app: section 4), A1502 (the share extension and the folder `Share/` of the phone's module: section 5), A1503 (Mac: section 6). The lead writes the proto block, the generated Swift (`pitwall.pb.swift`), the limits (both files), the version table rows, the stubs of `Share/` with their public names, and the signing (section 7). No two cards change the same file.

**Protocol rules** (as parts 9 to 11). The arms `Command` 128 and 129 and `CommandResult` 85 and 86 are at the end of their `oneof`, protocol 2 only (CONTRACTS-7.md 6.5), with their row in the version table (`engine/net/src/version.rs`). On a connection of version 1 a host answers `INVALID_ARGUMENT` "This command needs protocol 2." New fields: `SaveIdea` 8 to 10, `Idea` 10 to 12 (11 of part 11 holds 9). As every command of part 10, none is open to the device `cli`: `FAILED_PRECONDITION` "Use the app." (CONTRACTS-10.md 2.2). The numbers come after those of parts 11 to 14, which other workspaces hold (`Command` up to 127, `CommandResult` up to 84).

## 1. Limits

The first five are written once in `engine/core/src/limits.rs` and once in `apple/PitwallKit/Sources/PitwallKit/Limits.swift`. The last three are of the phone only, in `Limits.swift`.

| Name | Value | For |
|---|---|---|
| `IDEA_PHOTO_MAX_BYTES` | 917504 (896 KiB) | `data` of one photo. One photo is one command, below `MAX_MESSAGE_FRAME` (1 MiB) with room for the rest of the frame |
| `IDEA_PHOTOS_MAX` | 10 | photos of one idea |
| `IDEA_PHOTO_MAX_EDGE` | 4096 | `width` and `height` of a photo, each, in pixels |
| `IDEA_PHOTO_UNPLACED` | 7 days | a photo that no saved idea lists is removed after this |
| `IDEA_URL_MAX_BYTES` | 2048 | `url` of an idea |
| `IDEA_PHOTO_EDGE` | 2560 | the phone scales the long edge of a photo down to this |
| `SHARE_SEND_TIMEOUT` | 20 s | the share extension waits this long for charlot, from Save to the answer of `save_idea` |
| `SCREENSHOT_CARD_SHOWN` | 8 s | the screenshot card of the app hides by itself after this, unless touched |

## 2. The store (E1501)

### 2.1 Migration `engine/migrations/0014_part15.sql`

Appended last to `MIGRATIONS` (its place is its version: after part 11's `0009_part11.sql`). The file name `0014` leaves 0010 to 0013 to part 12, which holds them in another workspace. It only adds (`docs/TODO.md` 13.4 rule 4, `scripts/migrations-check.py`): the `CHECK` of `source` stays as it is, and a shared idea is stored as `typed` with `shared` 1, so a build of part 11 still reads every row.

```sql
-- Part 15 (CONTRACTS-15.md 2.1). Additive: ideas that change, their link,
-- the mark of a shared idea, and their photos.
ALTER TABLE idea ADD COLUMN edited_ms INTEGER NOT NULL DEFAULT 0;
ALTER TABLE idea ADD COLUMN url TEXT NOT NULL DEFAULT '';
-- 1: the idea came from the share sheet. Its `source` is stored `typed` and
-- read `shared` (2.2).
ALTER TABLE idea ADD COLUMN shared INTEGER NOT NULL DEFAULT 0 CHECK (shared IN (0, 1));

-- A photo is sent before the idea that lists it, so it has no foreign key.
-- `place` is its position in the idea, NULL until a save lists it.
CREATE TABLE idea_photo (
  photo_id    TEXT PRIMARY KEY NOT NULL,
  idea_id     TEXT NOT NULL,
  place       INTEGER,
  media_type  TEXT NOT NULL CHECK (media_type IN ('image/jpeg')),
  width       INTEGER NOT NULL,
  height      INTEGER NOT NULL,
  data        BLOB NOT NULL,
  device_id   TEXT NOT NULL,
  saved_ms    INTEGER NOT NULL
);
CREATE INDEX idea_photo_by_idea ON idea_photo (idea_id, place);
-- The cleanup of 2.2 reads no bytes of a photo to find the old unplaced ones.
CREATE INDEX idea_photo_unplaced ON idea_photo (saved_ms) WHERE place IS NULL;
```

The photo bytes live in the database, in a table of their own, so a list never reads them, a move of the host (part 8) and the backup before a migration carry them, and an idea and its photos change in one transaction.

### 2.2 What the store keeps

- **The source `shared`.** The protocol's `source` `shared` is stored as `source` `typed` with `shared` 1, and every read gives `shared` back for such a row. Nothing else of the engine sees the column.
- **An edit.** `edited_ms` is when the owner last changed the idea on a device, 0 for an idea never changed. A save of a stored idea changes it only when its `edited_ms` is above the stored one: then `title`, `body`, `url`, `edited_ms` and the photos change, and nothing else (`summary`, `transcript`, `source`, `created_ms`, `device_id`, `saved_ms`, `talk_id` stay). Else nothing changes: a retry, or an older edit that came late.
- **The photos of an idea.** The listed photos get `place` 0, 1, 2… in the order of the list. A photo of the idea that the list leaves out is deleted. Both in the transaction of the save.
- **Unplaced photos.** A photo with `place` NULL and `saved_ms` older than `IDEA_PHOTO_UNPLACED` is deleted at each `put_idea_photo` (one `DELETE`, no timer).
- **The voice agent of part 11** saves through the same store call, with `edited_ms` 0, `url` empty and no photos: unchanged for it. Its tool `find_ideas` also finds the query in `url`.

## 3. The commands (E1501)

| Command | Result | Rules |
|---|---|---|
| `save_idea` (99, changed) | `idea` (66) | The rules of CONTRACTS-10.md 2.2, and: `source` is `voice`, `typed` or `shared`. `edited_ms` 0 or above. `url` empty, or `http://` or `https://` then at least one character, with no space and no control character, at most `IDEA_URL_MAX_BYTES`. `photo_ids`: at most `IDEA_PHOTOS_MAX`, each a UUID in lower case, none twice, else `INVALID_ARGUMENT`. A stored `idea_id` whose `edited_ms` is not below the one sent (a retry, or an older edit that came late): nothing changes and the answer is the stored idea, before any check of the photos. Else each listed photo must be stored with this `idea_id`, else `FAILED_PRECONDITION` "Photo <photo_id> is not on this host. Send it first." and nothing changes. A new `idea_id`: stored as before, with `edited_ms`, `url` and the photos. A stored one with an older `edited_ms`: 2.2, "An edit". The answer is the idea as stored, with its photos |
| `put_idea_photo` (128) | `idea_photo` (85) | `photo_id` and `idea_id` UUIDs in lower case. `media_type` `image/jpeg`; `data` of 1 to `IDEA_PHOTO_MAX_BYTES` bytes that start with `FF D8 FF`; `width` and `height` 1 to `IDEA_PHOTO_MAX_EDGE`; else `INVALID_ARGUMENT`. A stored `photo_id` of the same idea: nothing changes, the answer is the stored photo (a retry). Of another idea: `INVALID_ARGUMENT`. When the idea holds `2 × IDEA_PHOTOS_MAX` photos already, placed or not: `LIMIT_EXCEEDED` "This idea has too many photos waiting." `device_id` is the caller's device, `saved_ms` the engine's clock. The idea itself need not exist yet |
| `read_idea_photo` (129) | `idea_photo_data` (86) | The bytes of one stored photo, placed or not. Unknown: `NOT_FOUND` |
| `list_ideas` (100, changed) | `ideas` (67) | Each idea also with `edited_ms`, `url` and `photos` (no bytes), in the order of `place`. `IDEA_LIST_BYTES` counts them |
| `read_idea` (105, changed) | `idea` (66) | As `list_ideas`, with the transcript |

None is stored as a command result for replay beyond the usual rules. Tests with the prefix `e1501_`: the migration of a store of part 11 with ideas of each kind (every row kept, the new columns at their defaults, a `shared` idea saved after and read back as `shared`, and stored as `typed` with `shared` 1); a new idea with photos; an edit that changes the title, the body, the link and the photos (one removed, one added, the order changed); an older edit and a retry that change nothing; a photo not sent; each refusal of each rule above, one test each; the unplaced cleanup with a fake clock; the list and the read with photos and no bytes; `find_ideas` by link; `cli` refused for the two new commands; the two new arms refused on protocol 1.

## 4. The iPhone app (A1501)

Everything in the look of the Ideas tab as it is (PhoneTheme, the dark surfaces, the row of `IdeaRowView`, the top bar of `IdeaScreen`), with every value and action in the `Values` and `Actions` structs of each screen, as the screens of the app do, so that `PhoneShots` and the fixture host draw them.

### 4.1 The editor

One screen, `IdeaEditor`, for a new idea and for an existing one. It opens as a sheet at full height.

- **The top bar.** Cancel on the left, "New idea" or "Edit idea" in the middle, Save on the right (semibold; off while the title is empty). Cancel with a change asks "Discard changes?" (Discard, Keep editing).
- **The title.** A field of several lines, in the size of the title of `IdeaScreen`, "Title" as its placeholder, the keyboard up at once for a new idea. Return moves to the body. At `IDEA_TITLE_MAX_BYTES` it takes no more, and a small count shows from 80 % of it.
- **The body.** Text of several lines under the title, "Add details" as its placeholder, as long as it needs. The keyboard's own dictation works in both fields; nothing else is needed for the voice.
- **The link**, when the idea has one: one row with the site and the path, and a cross that removes it. The editor never asks for a link: one comes from the share sheet.
- **The photos.** A row of square thumbnails (the first photo first), each with a cross, and a tap opens it full screen (4.4). After them, an "Add photo" tile while the idea has fewer than `IDEA_PHOTOS_MAX`. It opens a menu: Photo Library, Screenshots, Take Photo. The two pickers are `PhotosPicker` (no permission asked; Screenshots is the filter `.screenshots`), up to the photos left; Take Photo is the camera (`UIImagePickerController`, `NSCameraUsageDescription` exists already). A photo that cannot be read shows one line under the row: "This photo could not be added."
- **A voice idea** keeps its summary and its transcript: the editor changes only the title, the body, the link and the photos, and says so in one grey line at the bottom: "The summary and the talk stay as they are."
- **Save.** A new idea: `source` `typed`, `edited_ms` 0. An existing one keeps its `source` (a `shared` idea stays `shared`): the same `idea_id`, `edited_ms` the phone's clock now, the same `source`, `summary`, `transcript` and `created_ms`. Then the save of 4.3. The sheet closes at once: the save never fails (CONTRACTS-10.md 5.2).

**Where it opens.** The quick field of the Ideas tab stays, and Return still saves its line as before. A button at its right (`square.and.pencil`) opens the editor, with the text of the field as the title. On the screen of one idea, "Edit" at the right of the top bar.

### 4.2 Photos on the phone

- **The encoding.** Each photo, as it is added: read with ImageIO (`CGImageSourceCreateThumbnailAtIndex` with `kCGImageSourceThumbnailMaxPixelSize` `IDEA_PHOTO_EDGE`, `kCGImageSourceCreateThumbnailWithTransform` true, so the memory stays small and the photo stands the right way), then JPEG at quality 0.8. Above `IDEA_PHOTO_MAX_BYTES`: quality 0.6, then the long edge times 0.8 at each step, until it fits. It never goes below a long edge of 640: then "This photo is too large." The code is `IdeaPhotoEncoder` of `Share/` (5.4), so the extension encodes the same way.
- **The files.** A photo gets a UUID in lower case and is written at once to `<PhoneFolder>/idea-photos/<photo_id>.jpg`, with the same file protection as `ideas-pending.json`. `PhoneIdea` gets `url`, `editedMs` and `photos` (each: `photo_id`, `width`, `height`, `bytes`), all in `ideas-pending.json`; the bytes stay in the files.
- **The send** (the send of an idea in `IdeasStore`): first `put_idea_photo` for each photo of the idea that this run has not sent yet (one at a time, in order), then `save_idea` with the photo IDs. An answer `FAILED_PRECONDITION` for a photo sends that photo again once, then the save. A refusal is kept as today (`refused`), with its reason on the idea.
- **Kept after the answer.** The files of a saved idea stay in `idea-photos/`, which is then the cache: a photo already on the phone is never read from charlot. A photo that is not on the phone (a photo of an idea of another device, or the phone was set up again) is read with `read_idea_photo` when it is first shown, and written to the cache. A photo that an edit removed is deleted from the folder after the answer.
- **An older host.** A host of part 11 answers a save with photos `INVALID_ARGUMENT` on `put_idea_photo` ("unknown command" or the protocol error), and answers an edit with the stored idea, its `edited_ms` 0. The phone checks that the answer holds the `edited_ms` it sent: when not, the idea stays in the file and its reason is "Your Mac runs an older Bastion. Update it to save this change." Nothing is lost.

### 4.3 The pending file holds edits too

An edit is written to `ideas-pending.json` as a whole idea, in place of any waiting version of the same `idea_id`. One save at a time for each `idea_id` (as today). When an answer comes for a version that is no longer the one waiting (the owner edited it again while it was on its way), the waiting one stays in the file and goes next: only an answer whose `edited_ms` equals the waiting one's takes it out. The list shows the waiting version.

### 4.4 The screen of one idea

- **Photos** under the meta line: one large photo when there is one, else a row that scrolls sideways. A tap opens the photo full screen on black: pinch and double tap zoom, a swipe moves to the next one, a swipe down closes it, and a Share button (the system share sheet with the image).
- **The link** under the photos: one row with the site, the path in grey, and an arrow. A tap opens it (`openURL`: Safari, or the X app for an `x.com` link).
- **The meta line** adds "edited <relative date>" when `edited_ms` is above 0, and the source `shared` reads "shared".
- **Edit** at the right of the top bar (4.1).

### 4.5 The list

A row of an idea with photos shows the first one as a square thumbnail at its right (from the cache, else read in the background for the rows on screen only); a row with a link and no photo shows the link mark and the site. `shared` reads "shared" where `typed` reads "typed".

### 4.6 A screenshot in Bastion

- **Seen.** `UIApplication.userDidTakeScreenshotNotification`, while the app is in front. The image is the app's own window, drawn at once (`UIGraphicsImageRenderer` and `drawHierarchy(in:afterScreenUpdates: false)`): no permission, and it is what the owner saw. Not while the editor is open, the photo viewer is open, or a talk runs.
- **The card.** From the bottom, above the tab bar, in the raised surface of the theme: the thumbnail on the left, "Screenshot" and one grey line "Keep it with an idea", and three buttons: **New idea** (first), **Add to an idea**, **Share**. A cross closes it. It hides by itself after `SCREENSHOT_CARD_SHOWN`, unless the owner touched it. A second screenshot takes the place of the first.
- **New idea**: the editor of 4.1 with the screenshot as its first photo and the keyboard in the title. `source` `typed`.
- **Add to an idea**: a sheet with the ideas of the list, newest first, and a search field at the top; a tap opens the editor of that idea with the screenshot added at the end (when it has `IDEA_PHOTOS_MAX` photos already, the row says "Full" and cannot be picked). Save sends the edit.
- **Share**: the system share sheet with the image.

### 4.7 What the share extension left

The share extension (section 5) writes into the shared folder. At each start of the app and each time it comes to the front, before anything else of the Ideas tab: the app takes each item of the shared inbox (`SharedInbox.items`, 5.4) into `ideas-pending.json` and `idea-photos/`, in the order they came, then removes them from the inbox (`SharedInbox.remove`), and the save of 4.3 goes as for any idea. An item that the extension has sent already (it says `sent`) is not saved again: the app only puts its idea into the list. The photos of every item move into `idea-photos/` either way, so they are never read from charlot. And the app writes `SharedHosts` (5.4) at each start and each time its host records change, so the extension dials the same host.

### 4.8 Tests

Prefix `a1501_`: the editor's values (new, edit, voice idea, the title limit, Discard); the encoding of a large photo, a tall one and a turned one (EXIF) to the limits; the pending file with photos, an edit in place, an edit while a save is on its way (4.3), an older host's answer (4.2); the send order (photos, then the idea) with a photo sent again after `FAILED_PRECONDITION`; the cache (no read when the file is there, one read when not); the import of a shared inbox with a sent and an unsent item; the screenshot card (shown, hidden after its time, not while the editor is open, Add to an idea with a full idea). Screenshots from the Simulator with the fixture host: the editor (new, with three photos and a link), the idea screen with photos and a link, the photo viewer, the list with thumbnails, the screenshot card, the Add to an idea sheet.

## 5. The share extension (A1502)

### 5.1 The target

- `apple/PhoneApp/ShareExtension/`, a target of type `app-extension` in `project.yml`, embedded in the app, bundle ID `com.marclamy.bastion.share`, display name "Bastion", the icon of the app. It links the package product `PitwallPhoneUI`, so the card has the app's own theme, and its one principal class hosts `ShareExtensionEntry.controller(for:)`. No code of the extension path calls `UIApplication.shared`.
- **What it takes** (`NSExtensionActivationRule`, a dictionary): `NSExtensionActivationSupportsWebURLWithMaxCount` 1, `NSExtensionActivationSupportsImageWithMaxCount` `IDEA_PHOTOS_MAX`, `NSExtensionActivationSupportsText` true. So it shows for a link, a text, a screenshot (from its own Share button) and photos.
- **Entitlements of both targets.** The App Group `group.com.marclamy.bastion`. The extension also lists `keychain-access-groups` with `$(AppIdentifierPrefix)com.marclamy.bastion`, which is the group where the app keeps its device keys today (its App ID, the default group): it reads them with no move and no new pairing. The app's own keychain does not change.

### 5.2 The card

In the dark look of the app (the extension shows the same `PhoneTheme`):

- **Top:** Cancel on the left, "To charlot" in the middle (the name of the first host record; "To your Mac" with none), Save on the right.
- **What came:** the photos as a row of thumbnails; or a link card (the title of the page and the site, the clean link in grey on one line); or the text, its first lines.
- **Title:** a field, filled in this order: the title that the sharing app gave (`attributedTitle` or `attributedContentText`), else the page title from `LPMetadataProvider` within 3 s, else the first line of a text, else "Shared link: <site>" or "Shared photo". The owner can change it.
- **Note:** "Add a note", several lines, optional: the body of the idea. The keyboard is not up at first. A shared text goes into the body after the note (less the line that became the title), and a link longer than `IDEA_URL_MAX_BYTES` goes into the body too, so nothing shared is lost.
- **Save:** the button becomes "Saving to charlot…", then "Saved to charlot" with a check, and the card closes 0.6 s later. After `SHARE_SEND_TIMEOUT` with no answer: "Saved on this iPhone. It goes to charlot when Bastion opens." and a Done button. With no host record: "Saved on this iPhone. Pair Bastion with your Mac to send it." The idea is never lost: it is in the shared inbox before anything is sent.

**The clean link.** For `x.com` and `twitter.com`: the host becomes `x.com`, and the query keys `s`, `t` are removed. For every link: the query keys that start with `utm_` are removed. Nothing else changes.

**The idea.** `source` `shared`, `title` and `body` as above, `url` the clean link, the photos encoded by `IdeaPhotoEncoder` (4.2), `created_ms` now, `edited_ms` 0, a new `idea_id`.

### 5.3 How it travels

1. **Written first.** The idea and its photos go into the shared inbox (`SharedInbox.add`) before Save shows anything else.
2. **Sent by the extension.** It reads `SharedHosts` and dials the first record as the app does (`Connection` with `KeyedCredentials`, the device key through `KeychainDeviceKeys(service: PhoneFolder.keychainService)`, `TailnetCheck`, `WebSocketDialer`), sends each photo then the idea (4.2), and on the answer marks the item `sent` with the stored idea (`SharedInbox.markSent`), then closes the connection. It reads only the answers of its commands: the `host` stream that `Connection` subscribes to after `welcome` is left unread, and the connection is short. It keeps itself alive with `ProcessInfo.performExpiringActivity` while it sends.
3. **Or later by the app** (4.7), when no answer came in time.

### 5.4 The folder `Share/`

`apple/PhoneApp/Sources/PitwallPhoneUI/Share/`, in the module that both the app and the extension use. The lead writes its public names and stubs; A1502 writes the bodies.

- `SharedFolder`: the App Group's folder (`containerURL(forSecurityApplicationGroupIdentifier:)`), or a folder given by a test.
- `SharedInbox`: `shared-inbox.json` and `shared-photos/<photo_id>.jpg` in the shared folder. `add`, `markSent`, `items`, `remove` (the app removes items only after its own pending file holds them, so a crash loses nothing). Every read and write under `NSFileCoordinator`, since two processes share it; the file is written atomically with `completeFileProtectionUntilFirstUserAuthentication`. A file that does not parse is moved aside as `ideas-pending.json` is.
- `SharedHosts`: `hosts.json` of the shared folder, a copy of the app's host records, written by the app, read by the extension.
- `IdeaPhotoEncoder`: 4.2, the encoding.
- `SharedLink`: the clean link of 5.2.
- `ShareCard` and its values: the card of 5.2, so `PhoneShots` draws it on the Mac. `ShareExtensionEntry`: the door of the extension.

### 5.5 Tests

Prefix `a1502_`: the inbox (add, mark sent, items, remove, two writers, a broken file), the clean link (X with `s` and `t`, `utm_`, a link with nothing to clean), the title order, the encoder (shared with 4.8: a test of its own here), the send with the fake transport (photos then idea, the answer marks it sent, a timeout leaves it waiting). Screenshots of the card from `PhoneShots`: a link, three photos, a text, Saving, Saved, saved on the phone. And one run in the Simulator: Safari, Share, Bastion, Save, with the fixture host.

## 6. The Mac app (A1503)

The Ideas page of the Dashboard (`DashboardIdeasPage`, as part 11 left it):

- The selected idea shows its photos under its title (a row of thumbnails, `read_idea_photo`, kept in memory for the page; a click opens the photo large in a sheet, Esc closes it) and its link (a row; a click opens it in the browser).
- The list: "shared" as a source, and a photo mark with the count on a row with photos.
- "edited <date>" in the meta line of an edited idea.
- Tests with the prefix `a1503_`: the values of the page for an idea with photos and a link, and the read of each photo once.

## 7. Signing and TestFlight (the lead)

- **The App IDs.** `com.marclamy.bastion` (exists) gets the App Group capability; `com.marclamy.bastion.share` is new, with the App Group. The group `group.com.marclamy.bastion` is registered. The CI archive signs automatically with `-allowProvisioningUpdates` and the App Store Connect key: the lead checks first, with one archive on this Mac using the same key and the same command, that it registers both and that the export works. When it cannot register the group, the lead stops and asks the owner to add it in the developer site.
- **`testflight.sh`** (the old path by hand) is not changed: the CI is the path since 22 Nov.

## 8. Not in part 15

Other places to send to: a chat, a new workspace, Chief (`docs/TODO.md` 89.2). The share menu of the Mac. The page of a shared link kept by the host (its text and a picture). Editing on the Mac. Deleting an idea. A chip "Your latest screenshot" that reads the whole photo library. Live updates of ideas between devices (each page refreshes, as in part 10).
