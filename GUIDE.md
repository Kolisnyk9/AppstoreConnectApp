# App Store Connect Localization Editor — User Guide

## Overview

This macOS app manages App Store Connect content for every language at once:

| Sidebar section | Shortcut | What it does |
|---|---|---|
| **Text & Localizations** | ⌘1 | Name, subtitle, keywords, description, promotional text, What's New, URLs; JSON import/export |
| **Screenshots** | ⌘2 | Folder-driven uploads for iPhone, iPad and Mac |
| **App Previews** | ⌘3 | Folder-driven preview video uploads |
| **Header & Search** | ⌘4 | iOS 27 creative assets: product page header and search results asset, per language |
| **Asset Library** | ⌘5 | Browse every uploaded image/video, including unsubmitted and archived ones |
| **Ratings & Reviews** | ⌘6 | Ratings per country, star breakdowns, reply to reviews |
| **ASO** | ⌘7 | Keyword rank tracking per country |
| **Check & Submit** | ⌘8 | Attach a build, check the version, submit it for review, release it |

Switch apps with the app switcher at the top of the sidebar (⇧⌘O) and versions with the version menu under it. It supports multiple API key profiles, so you can manage several teams or accounts.

> **New users:** open the in-app **Guide** (the **?** button at the bottom of the sidebar, or ⌘?). It covers everything below and has a **Starter kit** button that creates a correctly structured folder — `localizations.json` plus `screenshots/`, `previews/` and `creative/` with one folder per language of the open app.

> **File naming reference:** every folder and file-name rule (screenshots, previews, header & search assets, JSON) is collected in **[docs/FILE_FORMATS.md](docs/FILE_FORMATS.md)**.

---

## Prerequisites

Before using the app you need an **App Store Connect API key**. You will need three pieces of information:

| Field | Where to find it |
|-------|-----------------|
| **Issuer ID** | [App Store Connect → Users and Access → Integrations → App Store Connect API](https://appstoreconnect.apple.com/access/integrations/api) — shown at the top of the page |
| **Key ID** | Same page — listed next to your key name (e.g. `ABC1234DEF`) |
| **Private Key (.p8 file)** | Downloaded once when you created the key. If you lost it, you must generate a new key |

> The API key must have at least **App Manager** or **Admin** role to read and update app metadata.

---

## Creating a Profile

### Step 1 — Open the app

When you launch the app for the first time you will see an empty **Profiles** screen with the message _"No Profiles — Create a profile with your App Store Connect API key to get started."_

### Step 2 — Click "New Profile"

Click the **New Profile** button in the top-right corner. A sheet will appear with four fields.

### Step 3 — Fill in the form

| Field | What to enter | Example |
|-------|--------------|---------|
| **Profile Name** | A friendly label (your choice) | `My Team` |
| **Issuer ID** | UUID from App Store Connect | `57246542-96fe-1a63-e053-0824d011072a` |
| **Key ID** | Short alphanumeric ID | `ABC1234DEF` |
| **Private Key** | Contents of your `.p8` file | `-----BEGIN PRIVATE KEY-----` ... |

For the **Private Key** you have two options:

- **Browse** — Click the **Browse...** button, select your `.p8` file in the file picker. The contents will be pasted automatically.
- **Paste manually** — Copy the full contents of the `.p8` file (including the `-----BEGIN PRIVATE KEY-----` and `-----END PRIVATE KEY-----` lines) and paste into the text editor.

### Step 4 — Click "Create"

The **Create** button is disabled until all four fields are filled in. Once you click it:

1. Your credentials (Issuer ID, Key ID, Private Key) are stored securely in the **macOS Keychain**.
2. The profile name is saved in the app's preferences.
3. The sheet closes and you return to the Profiles screen where your new profile appears.

---

## Using a Profile

### Selecting a profile

Click the **Select** button next to a profile name. The app will use that profile's API key to connect to App Store Connect and fetch your apps.

### Deleting a profile

Click the trash icon next to a profile. This removes the profile and **permanently deletes** the stored credentials from the Keychain.

---

## Editing Localizations

### Step 1 — Select an app

After selecting a profile, the app fetches all apps associated with your API key. Click on an app to continue.

### Step 2 — View localizations

The app finds the current **editable version** (Prepare for Submission, Waiting for Review, etc.) and loads all localizations.

Use the sidebar sections to move between areas:

- **Text & Localizations** — full editor for all per-locale fields: app name, subtitle, keywords, promotional text, description, What's New, support URL, and marketing URL. Each locale is shown as a card with an "App Information" section (name + subtitle) and a "Version Details" section (everything else).
- **Screenshots** — folder-driven upload workflow for iPhone, iPhone Duo, iPad and Mac screenshots. See the [Screenshots](#screenshots) section below.

### Editable Fields

| Section | Field | Notes |
|---------|-------|-------|
| App Information | App Name | May not be editable depending on app state |
| App Information | Subtitle | May not be editable depending on app state |
| Version Details | Keywords | Comma-separated |
| Version Details | Promotional Text | |
| Version Details | Description | |
| Version Details | What's New | Release notes |
| Version Details | Support URL | Required |
| Version Details | Marketing URL | Optional |

> **Note:** Support URL and Marketing URL are optional fields. They are only saved and exported when non-empty.

### Step 3 — Copy from previous version (optional)

If your app has a previous version in the **Ready for Distribution** state, a toggle labeled **"Auto-fill from previous"** appears in the Text tab's title bar. Toggle it on to pre-fill all locale What's New fields with the release notes from the prior version. You can then edit them as needed.

### Step 4 — Edit and save

Edit any field for any locale, then click **Save Changes**. Only the locales you actually modified are saved — the app tracks changes and sends PATCH requests only for dirty fields. After saving, any import highlight badges are cleared.

> **Tip:** If name or subtitle cannot be saved (e.g. the app is in review), the app will save everything else and show a warning.

---

## Screenshots

The **Screenshots** tab uploads PNG/JPG files from a folder on your disk to every locale on the selected app version. No drag-and-drop, no per-locale clicking — you point at a root folder, the app matches subfolder names to App Store locales, and you confirm how to handle conflicts.

> Full naming reference with examples: [docs/FILE_FORMATS.md → Screenshots](docs/FILE_FORMATS.md#3-screenshots).

### Folder layout

The root folder should contain one subfolder per locale, named with the App Store locale code (for example `de-DE`, `fr-FR`, `ja`, `zh-Hans`). Inside each subfolder, screenshots follow a slot-based naming convention:

| File name | Target slot | Display type |
|-----------|-------------|--------------|
| `screen_N.png` | iPhone slot N — 6.9" or 6.1"/6.3", picked by pixel size | `APP_IPHONE_67` / `APP_IPHONE_61` |
| `screen_N_duo.png` | iPhone Duo (foldable) slot N | `APP_IPHONE_DUO` |
| `screen_N_ipad.png` | iPad 13" slot N | `APP_IPAD_PRO_3GEN_129` |
| `screen_N_mac.png` | Mac slot N (macOS app records only) | `APP_DESKTOP` |

- `.png`, `.jpg` and `.jpeg` are accepted. Hidden files and anything not matching a pattern are ignored.
- `N` starts at 1 and is the position on the App Store. Missing numbers are compacted (`screen_1`, `screen_3`, `screen_5` upload as positions 1, 2, 3). Apple allows up to 10 per device.
- **Number-first names** from design tools work too: `01-offline-reader.png`, `2_home.png`, `3.png`, `04-settings_ipad.png`. The leading number is the position; it must be followed by `-`, `_`, a space or nothing.
- **No suffix → pixel size decides.** An unsuffixed file goes to whichever slot accepts its size, iPhone first. A 2064×2752 `screen_1.png` therefore lands in iPad even without `_ipad`. A file that fits no slot stays on iPhone 6.9" and fails the size check.
- One root folder can serve an iOS and a macOS app record: each picks up only its own platform's files.

**Device folders (optional).** Instead of suffixes you can group by device at the top level, with locale folders inside:

```
screenshots/
├── iPhone/en/screen_1.png       ← 6.9" or 6.1" by pixel size
├── iPad/en/screen_1.png         ← iPad 13"
├── iPhone-Duo/en/screen_1.png   ← iPhone Duo  (also: "iPhone Duo", "Duo")
└── Mac/en/screen_1.png          ← Mac         (also: "macOS")
```

Names are matched ignoring case, spaces, `-` and `_`. Device folders and plain locale folders can be mixed; when both supply the same locale, device and position, the device folder wins.

### Required dimensions

Portrait sizes shown; landscape (swapped) is accepted too.

| Device | Accepted dimensions | App Store slot |
|--------|---------------------|----------------|
| iPhone 6.9" | 1320 × 2868, 1290 × 2796, 1260 × 2736 | `APP_IPHONE_67` |
| iPhone 6.1"/6.3" | 1206 × 2622, 1179 × 2556 | `APP_IPHONE_61` |
| iPhone Duo | 2007 × 2853 (inner), 1398 × 2034 (outer) | `APP_IPHONE_DUO` |
| iPad 13" | 2064 × 2752, 2048 × 2732 | `APP_IPAD_PRO_3GEN_129` |
| Mac | 1280 × 800, 1440 × 900, 2560 × 1600, 2880 × 1800 | `APP_DESKTOP` |

Every file's pixel size is **checked before upload**. If any file in a locale doesn't match its slot, that locale stops with a message naming the file, its size and the accepted sizes — nothing is sent to Apple, so you don't wait minutes for the asset pipeline to reject it. The app never resizes images.

Screenshots left in the deprecated `APP_IPHONE_65` (6.5") and `APP_IPAD_PRO_129` (12.9" 2nd gen) slots are detected and can be removed with **Delete Legacy**; the app never uploads to them.

### English folder fan-out

A folder named `en/` fans out to **all four English storefronts**: `en-AU`, `en-CA`, `en-GB`, `en-US`. This is hard-coded as `ScreenshotFolderMap.fanOut` in `ScreenshotSync.swift` — edit that constant if you need different behavior. Any other folder name is matched verbatim against App Store locale codes.

### Selecting the folder

The **Screenshots** tab shows a path field and a **Browse...** button.

- **Browse...** opens the system file picker. Because the app runs in the macOS sandbox, this is the only way to grant read access to a folder the first time.
- The path field accepts a pasted path (and also shows the picked path), but the sandbox will only let you read folders you have previously granted access to via Browse.

Once a folder is chosen, the app scans it immediately and shows each locale as a card with a thumbnail strip of the current ASC screenshots alongside the files it found locally.

### Locale row status

Every locale card displays a status badge on the right:

| Status | Meaning |
|--------|---------|
| `ready — empty target` | ASC has no screenshots for this locale; a single click uploads the folder's files directly. |
| `needs merge` | ASC already has screenshots here; the app will open a per-slot merge sheet so you can pick Keep-Existing vs. Replace-With-Folder per slot. |
| `no folder match` | No subfolder on disk matched this locale code. |
| `uploading 3/10` | Currently uploading that locale's files. |
| `ASC processing (N left)` | All files committed, waiting for Apple's asset pipeline to finish ingesting (typically 10–60 s). |
| `uploaded N` | Successfully uploaded and processed. |
| Red badge | Failed upload — see the error detail on the row. |

### Additional row badges

- **`N pending` (orange)** — ASC still has that many screenshots in non-`COMPLETE` states (usually just processing). These are what ASC means by "uploads in progress"; they'll clear on their own or need Fix Problems if they fail.
- **`N problems` (red)** — ASC flagged one or more screenshots with `FAILED` state or delivery errors.
- **`N legacy slot` (red)** — screenshots stranded in the deprecated `APP_IPHONE_65` (6.5") or `APP_IPAD_PRO_129` (12.9" 2nd gen) slots. These cause ASC's "dimensions wrong" error and should be removed.

### Syncing — three modes

**Sync All** — uploads every ready locale in one click. Locales whose ASC state is empty upload directly. Locales with existing screenshots queue into the merge sheet one after another; confirming one advances to the next, cancelling stops the batch.

**Per-locale Merge…** — on any `needs merge` row, the Merge… button opens a sheet showing every slot side-by-side (current ASC screenshot vs. file from folder) with a radio pick per slot. "Replace all" / "Keep all" shortcuts are available.

**Bulk Merge (N)** — shown when ≥2 locales need a merge. Opens a sheet where you check off languages and pick a single action for the selected set; the opposite action applies to the unselected languages. Example: select the twelve locales where you want to keep existing screenshots, pick "Keep for selected" — the remaining merge-pending locales automatically get "Replace".

Uploads run with bounded concurrency (`maxConcurrentLocales = 2` by default, tunable in `ScreenshotsViewModel.swift`). Within a single locale, uploads are sequential so slot ordering is preserved.

### Problem recovery

When you see the orange **Fix Problems (N)** button in the header, one or more locales have screenshots in `FAILED` state or whose previous upload failed. Clicking it:

1. For each ASC-flagged screenshot, finds the matching local file (same device, same slot number) and does a delete + re-upload for just that slot.
2. For locales whose previous direct upload failed with no existing screenshots on ASC, re-runs the direct upload.
3. Refreshes ASC state so cleared problems disappear from the list.

Problem screenshots with no local file match are reported in the summary ("1 had no local match") and left alone — you can upload a new slot file and retry.

### Pending processing

The orange **Still processing (N)** header button opens a diagnostic sheet listing every ASC screenshot whose `assetDeliveryState.state` isn't `COMPLETE`, grouped by locale, with device, slot, filename, and the raw state label. Use the Refresh button inside the sheet to re-fetch as Apple's pipeline catches up; anything still listed after ~5 min usually needs Fix Problems.

### Delete All

The red **Delete All** button in the header wipes every screenshot from every locale on the current version. Use this as a recovery tool when ASC's state is wedged. Confirmation dialog shows the exact count before anything happens.

### Delete Legacy

The red **Delete Legacy (N)** button appears only when the app detects screenshots in the deprecated `APP_IPHONE_65` or `APP_IPAD_PRO_129` slots. It targets only those screenshots; your valid iPhone 6.9" (`APP_IPHONE_67`) and iPad 13" (`APP_IPAD_PRO_3GEN_129`) uploads are kept. This typically arises if an earlier run of the app uploaded to the wrong slot and those screenshots are now blocking review with "dimensions wrong" errors.

### Rate limiting

App Store Connect enforces both per-second burst limits and per-hour totals. Hitting either returns HTTP 429 with a `Retry-After` header. The app:

- Retries automatically on short cooldowns (≤60 s) with backoff.
- **Aborts immediately** if ASC requests a cooldown longer than 60 s — otherwise the UI would freeze for up to ~15 min. The affected locale surfaces as a failed row with the 429 message; you can retry manually after the cooldown clears.

If you frequently run into 429 on large batches:

- Drop `maxConcurrentLocales` to `1` in `ScreenshotsViewModel.swift`.
- Wait for the cooldown window to roll over (usually within the hour) before the next sync.
- Consider a second API key under a different team member for parallel work.

---

## App Previews

The **App Previews** tab uploads preview videos from a folder, the same way the Screenshots tab does.

> Full naming reference: [docs/FILE_FORMATS.md → App Previews](docs/FILE_FORMATS.md#4-app-previews-videos).

### Folder layout

One subfolder per locale (`en-GB`, `de-DE`, …; an `en` folder fans out to all English locales):

| File | Slot | ASC `previewType` |
|---|---|---|
| `video.mp4` | iPhone 6.9" slot 1 | `IPHONE_67` |
| `video_2.mp4`, `video_3.mp4` | iPhone 6.9" slots 2–3 | `IPHONE_67` |
| `video_ipad.mp4`, `video_2_ipad.mp4` | iPad 13" | `IPAD_PRO_3GEN_129` |
| `video_mac.mp4`, `video_2_mac.mp4` | Mac (macOS app records only) | `DESKTOP` |

`.mp4`, `.mov` and `.m4v` are accepted. ASC allows at most 3 previews per slot, so filenames with a slot number above 3 are ignored. Preview names must start with `video`; number-first names and device folders are screenshot-only.

### Spec checks

Each file's resolution and duration are read when the folder is scanned. Files outside Apple's rules (15–30 s; 886×1920 for iPhone, 1200×1600 or 900×1200 for iPad, 1920×1080 for Mac; ≤ 500 MB) get a **spec warning** badge. These are warnings only, and ASC makes the final decision.

### Syncing

- **ready — new**: the folder only fills empty slots, so nothing on ASC gets deleted.
- **will replace N**: ASC already has a preview in a slot the folder provides. Syncing deletes that preview and uploads the local file. Slots the folder doesn't provide are kept.
- **Sync All** asks for confirmation when anything would be replaced. **Only Empty Slots** skips those locales.

After upload, the app waits until Apple has accepted the bytes. Transcoding runs longer, and those previews show as **processing** until it finishes. Use refresh to check again. Add for Review is blocked until every preview has finished.

## Header & Search Results

iOS 27 / iPadOS 27 creative assets, one per language and placement:

- **Header**: the video or image at the top of the product page. Starts muted; viewers can unmute.
- **Search Results**: shown for the app in App Store search, always muted. Without one, Apple uses screenshots and previews.

Pick the placement with the switch at the top of the section, **Browse…** to a folder, check the rows, then **Upload**.

> Full naming reference: [docs/FILE_FORMATS.md → Header & Search Results](docs/FILE_FORMATS.md#5-header--search-results-imagesvideos).

### Folder layout

One subfolder per locale (`en` fans out to all English storefronts). Both placements can share a folder:

| File | Placement | Notes |
|---|---|---|
| `header.mp4` / `.mov` / `.m4v` | Header video | 3840×1646 (21:9), 5–30 s, 30 or 60 fps |
| `header.png` / `.jpg` | Header image | 3840×1646, or 5244×2950 PNG (16:9). Used only if there's no header video |
| `header_poster.png` | Header poster | Optional. The app finds the matching video frame and sends it as `previewFrameTimeCode` |
| `search.mp4` … | Search Results video | 3:2, 1920×1280 to 3840×2560, 5–30 s |
| `search.png` / `.jpg` | Search Results image | 3:2 in the same range, or 5244×2950 PNG |
| `search_poster.png` | Search Results poster | Optional |

Files in the root folder (masters, previews) are ignored. Folders for languages not on the version are listed and skipped.

### What happens on upload

1. Each **distinct** file (by SHA-256) is reserved in the app's Asset Library (`POST /v1/appAssetLibraryVideos` or `appAssetLibraryImages`, category `CREATIVE_ASSETS`), uploaded in chunks, and committed (`uploaded: true`).
2. The app waits until Apple has ingested it.
3. For every language using that file, a placement is created (`POST /v1/appAssetLibraryPlacements`, `PRODUCT_PAGE_HEADER_ASSET` or `APP_STORE_SEARCH_RESULTS_ASSET`, linked to the version localization). Only then is the previous placement removed, so a failure never leaves a language empty. Old files stay in the Asset Library.
4. Placements follow the version through review and go live when it's approved. Only the version in **Prepare for Submission** can be changed.

---

## Asset Library

The **Asset Library** section lists every image and video Apple stores for the app: screenshots, app previews and the new creative assets, whether they're live, in review, archived, or uploaded but never submitted. Filter by type and status, search, sort, and switch between grid and list. Click an asset to see its details, where it's used (placements) and every raw attribute Apple returns. The ruler button shows Apple's accepted sizes and placements.

| Status | Meaning | What to do |
|---|---|---|
| **Approved** | Reviewed and accepted; can be live or placed in versions, Custom Product Pages and experiments | Nothing |
| **In Review** | Waiting for App Review | Wait; reload to see the result |
| **Not Submitted** | Uploaded and processed but never sent for review ("Add for Review" in App Store Connect) | Add it for review in App Store Connect, or attach it to a version you submit |
| **Processing** | Apple is still ingesting/transcoding the file | Reload in a minute; re-upload if stuck > 10 min |
| **Rejected** | Review or processing rejected it (wrong size, corrupted file, guideline issue) | Check the accepted sizes, fix and upload a replacement |
| **Archived** | Belonged to a replaced version; kept for history | Nothing |

Each status chip has a tooltip, the **ⓘ** in the filter bar explains all of them, and the asset details show an **ⓘ** for the selected asset's status.

> Apple's Asset Library API is live but not yet in Apple's published OpenAPI spec, and only the read endpoints are verified. The section is therefore read-only: upload new creative assets in App Store Connect.

---

## Check & Submit

Takes a version from finished text to the App Store. The API key needs the **Admin** or **App Manager** role.

1. **Build.** Pick a build uploaded for this version. If Apple still needs the export compliance answer, the card asks for it.
2. **After approval.** Release automatically, manually, or not before a date. Updates can also use a 7-day phased release.
3. **Check before submitting.** **Run Check** reads what's saved in App Store Connect, so save your text first. **Must fix** lists what Apple is likely to refuse; **Worth a look** lists the rest. Each item opens the section where you fix it.
4. **Submit for Review…** Runs the check again and asks before sending. While the version waits or is in review, **Remove from Review…** takes it back.
5. **Release Now…** Appears once a manual or scheduled version is approved. It can't be undone.

The check doesn't cover app privacy answers, age rating, pricing or agreements. Apple checks those on submission, and its reasons are shown if it refuses.

Two cases are left to App Store Connect: a version App Review **rejected**, and a draft submission that already contains **other items** (in-app events, purchases), because submitting would send those too.

---

## Security

- Credentials are stored in the **macOS Keychain** using the Security framework — they are never written to disk as plain text.
- The app uses **App Sandbox** with only two entitlements: outgoing network (HTTPS to Apple's API) and read-write user-selected file access (for the `.p8` file picker and JSON import/export).
- JWT tokens are generated locally using **CryptoKit** (ES256) and expire after 20 minutes.

---

## Troubleshooting

| Problem | Solution |
|---------|----------|
| "No editable version found" | Make sure your app has a version in Prepare for Submission (or similar editable state) in App Store Connect |
| "HTTP 401" or "HTTP 403" | Check that your Issuer ID, Key ID, and Private Key are correct. Verify the API key has sufficient permissions |
| "No Apps Found" | The API key may not have access to any apps, or the key role is too restrictive |
| Private key won't parse | Ensure you pasted the full `.p8` file including the BEGIN/END lines |
| "Copy from previous" not shown | No previous version with state "Ready for Distribution" exists for this app |
| "Name/subtitle not editable" | The app info is in a non-editable state (e.g. app is in review). Version fields are still saved normally |
| "HTTP 409" | A field cannot be modified in the current app state. The app will skip it and save the rest |
| ASC says "There are still screenshot uploads in progress" on Add for Review | Open the Screenshots tab → click **Still processing (N)** to see exactly which locale/device/slot is stuck. Most clear within 1–2 min; use **Fix Problems** for anything still stuck after ~5 min |
| ASC says "The dimensions of one or more screenshots are wrong" | You have screenshots in a legacy slot (`APP_IPHONE_65` or `APP_IPAD_PRO_129`). Click **Delete Legacy (N)** in the Screenshots tab to remove them — your valid slots are kept |
| Upload stops with "N files wrong size for …" | A local file isn't one of the accepted sizes for its slot. Re-export at a size from [Required dimensions](#required-dimensions), or rename it with the right device suffix |
| A language folder is ignored | Its name isn't a locale on this version (e.g. `de` instead of `de-DE`), or the language hasn't been added to the version yet. See [docs/FILE_FORMATS.md](docs/FILE_FORMATS.md#2-language-folders-shared-by-every-upload) |
| HTTP 429 "RATE_LIMIT_EXCEEDED" | You've exceeded ASC's per-hour quota. The app retries short cooldowns automatically but aborts on cooldowns >60 s. Wait ~15 min and try again; drop `maxConcurrentLocales` to `1` if this is frequent |
| Pasted path in the Screenshots folder field fails | The app is sandboxed — pasting only works for folders you've previously granted access to via **Browse...**. Click Browse... and pick the folder once; the path will then work for subsequent sessions (within the same app launch) |
| Screenshot uploaded but shows red `N problems` badge | Apple's asset pipeline rejected the file (corrupted PNG, unsupported color profile, etc.). Click **Fix Problems** to delete + re-upload from the matching local file |
| HTTP 403 on `GET /v1/appScreenshots?filter[id]=...` | The API key role (App Manager / Developer) can't query that top-level endpoint. The app works around this by polling per-locale via `appStoreVersionLocalizations/{id}/appScreenshotSets` instead — no action needed |

---

## JSON Import / Export

You can bulk-update all localization fields — and app-wide settings such as categories and release type — by importing a JSON file, or export the current data as JSON for backup or as a template.

> Full field reference with examples: [docs/FILE_FORMATS.md → Text metadata JSON](docs/FILE_FORMATS.md#6-text-metadata-json).

### Opening the Sheet

Click the **Import / Export** button (square-and-arrow icon) in the title row of the **Text & Localizations** screen. The button only appears for editable versions.

### JSON Format

The JSON needs a top-level `"localizations"` key, an `"app"` key, or both. `"localizations"` is an object where each key is a full App Store Connect locale code (`en-US`, not `en` — the `en` folder shortcut is for media folders only):

```json
{
  "localizations": {
    "en-GB": {
      "name": "My App",
      "subtitle": "Best app ever",
      "keywords": "productivity,tools,organizer",
      "whatsNew": "Bug fixes and improvements.",
      "description": "Full app description here...",
      "promotionalText": "Try our new feature!",
      "supportUrl": "https://example.com/support",
      "marketingUrl": "https://example.com",
      "privacyPolicyUrl": "https://example.com/privacy",
      "privacyChoicesUrl": "https://example.com/privacy-choices"
    },
    "de-DE": {
      "name": "Meine App",
      "subtitle": "Beste App aller Zeiten",
      "keywords": "Produktivität,Werkzeuge,Organizer",
      "whatsNew": "Fehlerbehebungen und Verbesserungen.",
      "description": "Vollständige App-Beschreibung...",
      "promotionalText": "Probieren Sie unsere neue Funktion!",
      "supportUrl": "https://example.com/de/support",
      "marketingUrl": "https://example.com/de",
      "privacyPolicyUrl": "https://example.com/de/privacy",
      "privacyChoicesUrl": "https://example.com/de/privacy-choices"
    }
  }
}
```

### Field Names and Character Limits

| Field | JSON key | Character limit |
|-------|----------|----------------|
| App Name | `name` | 30 |
| Subtitle | `subtitle` | 30 |
| Keywords | `keywords` | 100 |
| Promotional Text | `promotionalText` | 170 |
| What's New | `whatsNew` | 4000 |
| Description | `description` | 4000 |
| Support URL | `supportUrl` | No limit (required) |
| Marketing URL | `marketingUrl` | No limit (optional) |
| Privacy Policy URL | `privacyPolicyUrl` | No limit |
| User Privacy Choices URL | `privacyChoicesUrl` | No limit |

### App-wide settings (`"app"`)

Optional settings that apply to the whole app rather than one language:

```json
{
  "app": {
    "primaryCategory": "PRODUCTIVITY",
    "secondaryCategory": "UTILITIES",
    "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT",
    "copyright": "2026 Example Ltd.",
    "releaseType": "SCHEDULED",
    "earliestReleaseDate": "2026-12-01T09:00:00Z",
    "ageRating": { "violenceCartoonOrFantasy": "NONE", "gambling": false }
  }
}
```

| Key | Allowed values |
|-----|----------------|
| `primaryCategory`, `secondaryCategory` | App Store category IDs such as `PRODUCTIVITY`, `UTILITIES`, `GAMES` (or a `GAMES_…` / `STICKERS_…` subcategory). `""` clears the secondary category |
| `contentRightsDeclaration` | `USES_THIRD_PARTY_CONTENT`, `DOES_NOT_USE_THIRD_PARTY_CONTENT` |
| `copyright` | Up to 200 characters |
| `releaseType` | `MANUAL`, `AFTER_APPROVAL`, `SCHEDULED` |
| `earliestReleaseDate` | ISO 8601 date; required when `releaseType` is `SCHEDULED` |
| `ageRating` | Only the answers you want to change (`NONE` / `INFREQUENT_OR_MILD` / `FREQUENT_OR_INTENSE`, or `true` / `false`); the rest are kept from App Store Connect |

Each part is saved separately on **Save Changes**, so one rejected value doesn't block the others. App Privacy answers and pricing can't be set through Apple's API — fill those in App Store Connect.

### Rules

- **All fields are optional** — only the fields you include are updated; missing fields are left unchanged.
- **Unknown locales are skipped** — if a locale in the JSON does not exist in your app, it is silently ignored.
- **Character limits are validated** — if any field exceeds its limit, an error is shown and the import is blocked.
- **`app` values are validated** — an unknown category, release type or content-rights value blocks the import with a message listing the allowed values.

### Importing

1. Open the **Import / Export** sheet.
2. Select the **Import** tab.
3. Paste your JSON into the text editor, or click **Load from File** to pick a `.json` file from disk.
4. The app immediately validates the JSON and shows a preview: which locales will be updated and which fields are present.
5. Click **Apply** to update the fields in the editor. Only fields whose values actually differ from the current data are changed.
6. Updated fields are highlighted in green. Close the sheet and click **Save Changes** to push the updates to App Store Connect. The highlights clear after saving.

### Exporting

1. Open the **Import / Export** sheet.
2. Select the **Export** tab.
3. Pick a scope: **App Metadata** (name, subtitle, description and keywords for every locale, plus an `app` header) or **All Fields** (every localization field). Both re-import as-is.
4. Click **Copy to Clipboard** to copy it, or **Save to File** to save a `.json` file to disk.
5. Use the exported JSON as a template — edit the values and re-import.
