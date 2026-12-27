# File & Folder Formats

How to lay out files on disk so the app can upload them to App Store Connect. This page covers every upload the app reads from disk:

1. [Recommended project layout](#1-recommended-project-layout)
2. [Language folders (shared by every upload)](#2-language-folders-shared-by-every-upload)
3. [Screenshots](#3-screenshots)
4. [App Previews (videos)](#4-app-previews-videos)
5. [Header & Search Results images/videos](#5-header--search-results-imagesvideos)
6. [Text metadata JSON](#6-text-metadata-json)
7. [Checklist](#7-checklist)

> **Shortcut:** in the app, open the **Starter Kit** help page and click **Create starter kit…**. It writes this whole folder structure for you, with one folder per language your app already has and a `localizations.json` pre-filled with your current text. Drop your files in and upload.

---

## 1. Recommended project layout

Keep one folder per app with a subfolder per upload type. Each upload screen is pointed at **its own** subfolder (the Screenshots screen at `screenshots/`, and so on).

```
MyApp-Store/
├── localizations.json        ← Text tab → Import / Export
├── screenshots/              ← Screenshots tab → Browse…
│   ├── en/
│   │   ├── screen_1.png
│   │   ├── screen_2.png
│   │   ├── screen_1_ipad.png
│   │   └── screen_2_ipad.png
│   ├── de-DE/
│   └── ja/
├── previews/                 ← App Previews tab → Browse…
│   ├── en/
│   │   ├── video.mp4
│   │   └── video_ipad.mp4
│   └── de-DE/
└── creative/                 ← Header & Search → Browse…
    ├── en/
    │   ├── header.mp4
    │   ├── header_poster.png
    │   └── search.png
    └── de-DE/
```

The names `MyApp-Store`, `screenshots`, `previews` and `creative` are only a convention: any name works. What matters is the **language folders** inside each one and the **file names** inside those.

---

## 2. Language folders (shared by every upload)

Every upload type uses the same rule: the folder you select contains **one subfolder per language**, and the subfolder's name is the **App Store Connect locale code**.

| Rule | Detail |
|---|---|
| Name = locale code | `de-DE`, `fr-FR`, `ja`, `pt-BR`, `zh-Hans` … written exactly as App Store Connect writes it (case matters). |
| `en` is special | A folder named `en` is used for **all four English storefronts**: `en-US`, `en-GB`, `en-AU`, `en-CA`. You can still add e.g. `en-GB/` next to it… but see the note below. |
| Unknown folders are skipped | A folder whose name isn't a language on the selected app version is ignored (the Header & Search screen lists them as "unmatched"). |
| Hidden files are skipped | Anything starting with `.` (e.g. `.DS_Store`) is ignored. |
| Root files are ignored | Files sitting directly in the selected folder (masters, PSDs, notes) are never uploaded. Only files inside language folders count. |

> **Note on `en` + `en-GB`:** if both exist, both apply to `en-GB`. For App Previews `en-GB` wins per slot and the skipped files are named after the scan; for screenshots whichever folder is read first wins per slot. Use either `en` or the four individual English folders, not both.

### Supported locale codes

```
ar-SA  bn-BD  ca     cs     da     de-DE  el     en-AU  en-CA  en-GB
en-US  es-ES  es-MX  fi     fr-CA  fr-FR  gu-IN  he     hi     hr
hu     id     it     ja     kn-IN  ko     ml-IN  mr-IN  ms     nl-NL
no     or-IN  pa-IN  pl     pt-BR  pt-PT  ro     ru     sk     sl-SI
sv     ta-IN  te-IN  th     tr     uk     ur-PK  vi     zh-Hans zh-Hant
```

Only languages that already exist on the app version are uploaded. Add a language to the version first (Text tab) if it's missing.

---

## 3. Screenshots

**Screen:** Screenshots tab → **Browse…** → select the `screenshots/` folder.

### 3.1 File names

| File name | Goes to | Position |
|---|---|---|
| `screen_1.png` | iPhone (slot picked by pixel size, see 3.3) | 1 |
| `screen_2.png` | iPhone | 2 |
| `screen_1_ipad.png` | iPad 13" | 1 |
| `screen_1_duo.png` | iPhone Duo (foldable) | 1 |
| `screen_1_mac.png` | Mac | 1 |

Pattern: **`screen_<N>[_device].<ext>`**

- `<N>` = position on the App Store, starting at **1** (`screen_0` is ignored). Gaps are fine: `screen_1`, `screen_3`, `screen_5` upload as positions 1, 2, 3.
- `_device` (optional) = `_ipad`, `_duo` or `_mac`. No suffix = iPhone.
- `<ext>` = `.png`, `.jpg` or `.jpeg` (case-insensitive).
- Apple allows at most **10 screenshots** per device per language.

**Design-tool exports also work.** A name that *starts* with a number is read as the position, so you don't have to rename exports:

| Exported name | Read as |
|---|---|
| `01-offline-reader.png` | iPhone, position 1 |
| `2_home.png` | iPhone, position 2 |
| `3.png` | iPhone, position 3 |
| `04-settings_ipad.png` | iPad, position 4 |

The number must be followed by `-`, `_`, a space, `.` or nothing. `10x-faster.png` is ignored.

Anything else (e.g. `cover.png`, `final.psd`) is ignored.

### 3.2 Required pixel sizes

Portrait sizes are listed; the landscape version (width and height swapped) is accepted too. Files are **checked before upload**, and a wrong size stops that language with a message listing the right sizes.

| Device | App Store Connect slot | Accepted sizes (px) |
|---|---|---|
| iPhone 6.9" | `APP_IPHONE_67` | 1320×2868, 1290×2796, 1260×2736 |
| iPhone 6.1"/6.3" | `APP_IPHONE_61` | 1206×2622, 1179×2556 |
| iPhone Duo | `APP_IPHONE_DUO` | 2007×2853 (inner), 1398×2034 (outer) |
| iPad 13" | `APP_IPAD_PRO_3GEN_129` | 2064×2752, 2048×2732 |
| Mac | `APP_DESKTOP` | 1280×800, 1440×900, 2560×1600, 2880×1800 |

The legacy slots `APP_IPHONE_65` (6.5") and `APP_IPAD_PRO_129` (12.9" 2nd gen) are **never uploaded to**. The app only detects screenshots left there and offers **Delete Legacy**, because they block review with a "dimensions wrong" error.

### 3.3 How the device is chosen

1. **Suffix wins.** `_ipad`, `_duo`, `_mac` always send the file to that device.
2. **No suffix → pixel size.** The app reads the image size and picks the slot that accepts it, iPhone first. So a 1179×2556 `screen_1.png` goes to the 6.1" slot, and a 2064×2752 `screen_1.png` goes to iPad even without `_ipad`.
3. **Nothing matches →** iPhone 6.9", which then fails the size check with a clear message.

### 3.4 Alternative: device folders

If you prefer grouping by device, put device folders at the top and language folders inside them. Then you don't need suffixes:

```
screenshots/
├── iPhone/              ← iPhone 6.9" or 6.1" (picked by pixel size)
│   ├── en/screen_1.png
│   └── de-DE/screen_1.png
├── iPad/                ← iPad 13"
│   └── en/screen_1.png
├── iPhone-Duo/          ← iPhone Duo
│   └── en/screen_1.png
└── Mac/                 ← Mac
    └── en/screen_1.png
```

Device folder names are matched loosely (case, spaces, `-` and `_` ignored):

| Folder name | Device |
|---|---|
| `iPhone`, `iphone` | iPhone (size decides 6.9" vs 6.1") |
| `iPad`, `ipad` | iPad 13" |
| `iPhone-Duo`, `iPhone Duo`, `iphone_duo`, `Duo` | iPhone Duo |
| `Mac`, `macOS` | Mac |

Both layouts can be mixed in one folder. A file with a suffix inside a device folder still follows its suffix. If the same language, device and position comes from two places, the device folder wins.

### 3.5 iOS vs macOS apps

The app reads the platform of the selected app and only uploads that platform's files. A macOS app takes only Mac files (`_mac` or `Mac/`), an iOS app takes everything else. One `screenshots/` folder can therefore serve both an iOS and a macOS app record.

### 3.6 Full example

```
screenshots/
├── en/                         → en-US, en-GB, en-AU, en-CA
│   ├── screen_1.png            1320×2868  → iPhone 6.9", #1
│   ├── screen_2.png            1320×2868  → iPhone 6.9", #2
│   ├── screen_3.png            1320×2868  → iPhone 6.9", #3
│   ├── screen_1_ipad.png       2064×2752  → iPad 13", #1
│   ├── screen_2_ipad.png       2064×2752  → iPad 13", #2
│   └── screen_1_mac.png        2880×1800  → Mac, #1 (macOS app only)
├── de-DE/
│   ├── 01-home.png             1320×2868  → iPhone 6.9", #1
│   └── 02-search.png           1320×2868  → iPhone 6.9", #2
└── ja/
    └── screen_1.png            1206×2622  → iPhone 6.1", #1
```

### 3.7 What happens on upload

| Locale status | Meaning |
|---|---|
| `ready — empty target` | Nothing on App Store Connect yet. Files upload directly. |
| `needs merge` | Screenshots already exist. A sheet lets you pick **Keep** or **Replace** per slot (or for many languages at once with **Bulk Merge**). |
| `no folder match` | No folder for this language. Nothing happens. |

---

## 4. App Previews (videos)

**Screen:** App Previews tab → **Browse…** → select the `previews/` folder.

### 4.1 File names

| File name | Goes to | Slot |
|---|---|---|
| `video.mp4` | iPhone 6.9" | 1 |
| `video_2.mp4` | iPhone 6.9" | 2 |
| `video_3.mp4` | iPhone 6.9" | 3 |
| `video_ipad.mp4` | iPad 13" | 1 |
| `video_2_ipad.mp4` | iPad 13" | 2 |
| `video_mac.mp4` | Mac (macOS apps only) | 1 |
| `video_2_mac.mov` | Mac | 2 |

Pattern: **`video[_<N>][_device].<ext>`**

- No number = slot 1. Slots go up to **3** (Apple's limit); `video_4.mp4` is ignored.
- `_device` = `_ipad` or `_mac`. No suffix = iPhone 6.9".
- `<ext>` = `.mp4`, `.mov` or `.m4v`.
- The name must start with `video`. Number-first names are **not** supported for previews.
- Device folders (section 3.4) are **not** supported for previews: use suffixes.

### 4.2 Video requirements

These are shown as **spec warnings** when the folder is scanned. They don't block the upload; Apple has the final word.

| Device | Resolution (px) | Duration | Max size |
|---|---|---|---|
| iPhone 6.9" | 886×1920 or 1920×886 | 15–30 s | 500 MB |
| iPad 13" | 1200×1600, 1600×1200, 900×1200, 1200×900 | 15–30 s | 500 MB |
| Mac | 1920×1080 | 15–30 s | 500 MB |

### 4.3 Example

```
previews/
├── en/
│   ├── video.mp4          → iPhone, slot 1
│   ├── video_2.mp4        → iPhone, slot 2
│   └── video_ipad.mp4     → iPad, slot 1
└── fr-FR/
    └── video.mp4          → iPhone, slot 1
```

Only slots present in the folder are replaced. A language with `video.mp4` only keeps its existing slot 2 and 3 previews on App Store Connect. **Sync All** asks before replacing anything; **Only Empty Slots** never replaces.

---

## 5. Header & Search Results images/videos

iOS 27 / iPadOS 27 creative assets, one per language:

- **Header**: the image or video at the top of the product page. Starts muted; viewers can unmute.
- **Search Results**: shown for your app in App Store search, always muted. Without one, Apple uses your screenshots and previews.

**Screen:** Header & Search → choose **Header** or **Search Results** at the top → **Browse…** → select the `creative/` folder → tick languages → **Upload**.

Both placements can live in the same language folder. Run the screen once per placement.

### 5.1 File names

| File name | Placement | Kind |
|---|---|---|
| `header.mp4` / `.mov` / `.m4v` | Header | Video |
| `header.png` / `.jpg` / `.jpeg` | Header | Image (used only if there is no `header` video) |
| `header_poster.png` / `.jpg` | Header | Poster frame for the video (optional) |
| `search.mp4` / `.mov` / `.m4v` | Search Results | Video |
| `search.png` / `.jpg` / `.jpeg` | Search Results | Image (used only if there is no `search` video) |
| `search_poster.png` / `.jpg` | Search Results | Poster frame for the video (optional) |

Names are case-insensitive. There is exactly **one** header and **one** search asset per language: no numbers, no device suffixes.

### 5.2 Requirements

| Placement | Video | Image |
|---|---|---|
| Header | **3840×1646** (21:9), 5–30 s, 30 or 60 fps | **3840×1646**, or **5244×2950** PNG (16:9) |
| Search Results | **3:2**, from 1920×1280 up to 3840×2560, 5–30 s, 30 or 60 fps | **3:2** in the same range, or **5244×2950** PNG |

Valid 3:2 sizes include 1920×1280, 2400×1600, 2880×1920, 3000×2000, 3840×2560.

Mismatches show as warnings; Apple makes the final decision. The live accepted sizes are also visible in **Asset Library → ruler button**.

### 5.3 Poster frame

A poster is the still frame shown before the video plays. Export the frame you want from your video as `header_poster.png` (or `search_poster.png`). The app finds the matching frame in the video and sends its timecode to Apple. You don't need to type a timecode. Posters are ignored for image assets.

### 5.4 Example

```
creative/
├── en/
│   ├── header.mp4            3840×1646, 15 s, 30 fps
│   ├── header_poster.png     frame exported from header.mp4
│   └── search.png            2880×1920
├── de-DE/
│   ├── header.png            3840×1646   (image header)
│   └── search.mp4            3000×2000, 10 s
└── master-header.mov         ← in the root: ignored
```

### 5.5 What happens on upload

- Identical files (same content) used by many languages are **uploaded once** and attached to each language.
- The new asset is attached before the old one is removed, so a failure never leaves a language empty.
- Only a version in **Prepare for Submission** can be changed. Assets go live with the version.

---

## 6. Text metadata JSON

**Screen:** Text tab → **Import / Export** (square-and-arrow icon) → **Import** → paste or **Load from File** → **Apply** → **Save Changes**.

### 6.1 Minimal example

```json
{
  "localizations": {
    "en-US": {
      "name": "My App",
      "subtitle": "Plan your day in seconds"
    }
  }
}
```

### 6.2 Full example

```json
{
  "app": {
    "primaryCategory": "PRODUCTIVITY",
    "secondaryCategory": "UTILITIES",
    "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT",
    "copyright": "2026 Example Ltd.",
    "releaseType": "AFTER_APPROVAL"
  },
  "localizations": {
    "en-US": {
      "name": "My App",
      "subtitle": "Plan your day in seconds",
      "keywords": "planner,todo,tasks,calendar,habits",
      "promotionalText": "New: widgets for your Home Screen.",
      "description": "My App helps you plan your day.\n\nFeatures:\n• Tasks\n• Reminders",
      "whatsNew": "Bug fixes and improvements.",
      "supportUrl": "https://example.com/support",
      "marketingUrl": "https://example.com",
      "privacyPolicyUrl": "https://example.com/privacy",
      "privacyChoicesUrl": "https://example.com/privacy-choices"
    },
    "de-DE": {
      "name": "Meine App",
      "subtitle": "Plane deinen Tag in Sekunden",
      "keywords": "planer,aufgaben,kalender,gewohnheiten",
      "whatsNew": "Fehlerbehebungen und Verbesserungen."
    }
  }
}
```

### 6.3 `localizations` fields

The keys of `localizations` are locale codes (section 2). The `en` shortcut does **not** apply here: write `en-US`, `en-GB`, etc.

| JSON key | App Store field | Limit |
|---|---|---|
| `name` | App Name | 30 characters |
| `subtitle` | Subtitle | 30 characters |
| `keywords` | Keywords (comma-separated, no spaces needed) | 100 characters |
| `promotionalText` | Promotional Text | 170 characters |
| `description` | Description | 4000 characters |
| `whatsNew` | What's New | 4000 characters |
| `supportUrl` | Support URL | — |
| `marketingUrl` | Marketing URL | — |
| `privacyPolicyUrl` | Privacy Policy URL | — |
| `privacyChoicesUrl` | User Privacy Choices URL | — |

Use `\n` for line breaks inside a string.

### 6.4 `app` fields (optional)

App-wide settings, not per language.

| JSON key | Allowed values |
|---|---|
| `primaryCategory`, `secondaryCategory` | `BOOKS`, `BUSINESS`, `DEVELOPER_TOOLS`, `EDUCATION`, `ENTERTAINMENT`, `FINANCE`, `FOOD_AND_DRINK`, `GAMES`, `GRAPHICS_AND_DESIGN`, `HEALTH_AND_FITNESS`, `LIFESTYLE`, `MAGAZINES_AND_NEWSPAPERS`, `MEDICAL`, `MUSIC`, `NAVIGATION`, `NEWS`, `PHOTO_AND_VIDEO`, `PRODUCTIVITY`, `REFERENCE`, `SHOPPING`, `SOCIAL_NETWORKING`, `SPORTS`, `STICKERS`, `TRAVEL`, `UTILITIES`, `WEATHER`, plus `GAMES_*` / `STICKERS_*` subcategories. `""` clears `secondaryCategory` |
| `contentRightsDeclaration` | `USES_THIRD_PARTY_CONTENT`, `DOES_NOT_USE_THIRD_PARTY_CONTENT` |
| `copyright` | Text, up to 200 characters |
| `releaseType` | `MANUAL`, `AFTER_APPROVAL`, `SCHEDULED` |
| `earliestReleaseDate` | ISO 8601 date, e.g. `2026-12-01T09:00:00Z`. Required when `releaseType` is `SCHEDULED` |
| `ageRating` | Only the answers you want to change, e.g. `{ "gambling": false, "violenceCartoonOrFantasy": "NONE" }` (`NONE` / `INFREQUENT_OR_MILD` / `FREQUENT_OR_INTENSE`, or `true` / `false`). Sent to Apple's `ageRatingDeclarations`; answers you leave out are kept |

Extra keys such as `name`, `platform`, `version` (written by the metadata export) are ignored, so exported files re-import cleanly.

App Privacy answers and pricing can't be set through Apple's API: fill those in App Store Connect.

### 6.5 Rules

- The file needs a top-level `localizations` key, an `app` key, or both.
- **Every field is optional.** Only fields present in the JSON change; missing fields stay as they are.
- Languages not on the app version are skipped.
- Any field over its limit, or an invalid `app` value, blocks the whole import with a message naming the locale and field.
- Import fills the editor only. Nothing reaches App Store Connect until you click **Save Changes**.
- **Export** gives you the current text in this exact format: the easiest way to get a template.

---

## 7. Checklist

**All uploads**
- [ ] Selected the right folder (the one *containing* the language folders)
- [ ] Language folders named with exact locale codes, or `en` for all English
- [ ] The languages exist on the app version
- [ ] The version is in **Prepare for Submission**

**Screenshots**
- [ ] `screen_1.png` … (iPhone), `screen_1_ipad.png` … (iPad), `_duo`, `_mac`
- [ ] Positions start at 1, max 10 per device
- [ ] PNG or JPG at an accepted pixel size

**App Previews**
- [ ] `video.mp4`, `video_2.mp4`, `video_3.mp4`, plus `_ipad` / `_mac`
- [ ] 15–30 s, accepted resolution, ≤ 500 MB

**Header & Search Results**
- [ ] `header.*` and/or `search.*` in each language folder, optional `*_poster.png`
- [ ] Header 3840×1646; Search 3:2 (1920×1280 – 3840×2560); or 5244×2950 PNG
- [ ] Videos 5–30 s at 30 or 60 fps

**JSON**
- [ ] Top-level `localizations` and/or `app`
- [ ] Full locale codes (`en-US`, not `en`)
- [ ] Within character limits
- [ ] Clicked **Save Changes** after **Apply**
