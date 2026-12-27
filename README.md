# App Store Connect Localization Editor

A native macOS app for managing App Store metadata and screenshots directly through the App Store Connect API. Edit app names, subtitles, keywords, descriptions, release notes — and upload screenshots across every locale — without leaving your desktop.

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
![Platform: macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-lightgrey)

> **Not affiliated with Apple.** This is an independent open-source tool that talks to Apple's public App Store Connect API. App Store, App Store Connect, iPhone, iPad and Mac are trademarks of Apple Inc.

## Features

### Text metadata
- **Multi-profile support** — manage multiple App Store Connect API keys for different teams or accounts
- **Localization editor** — edit all metadata fields (name, subtitle, keywords, description, promotional text, What's New, URLs) per locale
- **JSON import/export** — bulk-update localizations via JSON, or export current data as a template
- **AI-assisted generation** — optional Gemini integration for translating What's New text (bring your own Gemini API key in Settings)
- **Version management** — view all app versions, switch between editable and historical versions
- **Copy from previous version** — auto-fill release notes from the prior version

### Screenshots
- **Folder-based sync** — point at a `localizations/` folder on disk and the app maps subfolders to App Store locales automatically
- **Slotted file naming** — `screen_1.png`..`screen_N.png` for iPhone 6.9", `screen_1_ipad.png`..`screen_N_ipad.png` for iPad 13", `screen_1_mac.png`..`screen_N_mac.png` for Mac. Position in filename = position on App Store
- **iOS and macOS apps** — the platform is read off the selected app's own versions, and the scan takes only that platform's files. One export folder can therefore serve both records: a macOS app picks up `_mac` files and ignores the iPhone/iPad ones sitting beside them, and vice versa
- **English fan-out** — a single `en/` folder seeds all four English storefronts (`en-AU`, `en-CA`, `en-GB`, `en-US`)
- **Three sync modes** — direct upload for empty locales, per-locale merge sheet for slot-by-slot replacement, bulk merge to apply Keep/Replace across many locales at once
- **Problem recovery** — detects ASC-flagged screenshots (`FAILED` state or processing errors) and re-uploads them from your local files with one click
- **Legacy-slot cleanup** — identifies screenshots stranded in the legacy `APP_IPAD_PRO_129` slot and removes them without touching valid slots
- **Processing visibility** — shows screenshots still in Apple's asset pipeline so you can see exactly what ASC means by "uploads in progress"
- **Rate-limit aware** — automatic retry with exponential backoff on HTTP 429, bounded concurrency so ASC's hourly quota isn't hammered

### App Previews

- **Folder-driven video upload**: `<locale>/video.mp4` goes to the iPhone 6.9" slot, `video_ipad.mp4` to iPad 13", and `video_mac.mp4` to Mac. Add `_2` / `_3` for extra slots
- **Spec checks**: resolution and duration are read from each file and flagged when they fall outside Apple's App Preview rules
- **Slot-level replace**: only previews in slots the folder provides get replaced, and Sync All confirms before deleting anything
- **Transcoding visibility**: previews Apple is still processing are flagged, since they block Add for Review

### Header & Search Results
- **Creative assets for iOS 27** — upload the product page header and search results image or video per language from `creative/<locale>/header.*` and `search.*`
- **Poster frames** — drop in `header_poster.png` and the app finds the matching video frame for you

### More
- **Asset Library** — browse every image and video Apple stores for the app, including unsubmitted and archived ones
- **Ratings & Reviews** — ratings per country, star distribution, reply to reviews
- **ASO** — keyword rank tracking per country

### Check & Submit
- **Pre-check** — finds empty or too long text, dead links, missing or failed screenshots and previews, and missing build, export compliance or review contact before Apple does
- **Submit for review** — attach a build, submit the version, or remove it from review
- **Release** — release an approved version, choose manual or scheduled release, and run a 7-day phased release (pause, resume, release to everyone)

### General
- **Pin favorite apps** — pin frequently used apps to the top of the sidebar with drag-and-drop reordering
- **Secure credential storage** — API keys are stored in the macOS Keychain, never as plain text
- **App Sandbox** — runs with minimal entitlements (outgoing network + user-selected file access)

## Requirements

- macOS 14.0+ (Sonoma)
- Xcode 26+
- An App Store Connect API key with **App Manager** or **Admin** role

## Getting Started

1. Clone the repository:
   ```bash
   git clone https://github.com/Kolisnyk9/AppstoreConnectApp.git
   ```
2. Open `Appstoreconnect.xcodeproj` in Xcode.
3. Select the **Appstoreconnect** target → **Signing & Capabilities** and set **Team** to your own Apple developer team (and change the bundle identifier if Xcode asks). The project ships with the maintainer's team ID, which won't sign on your machine.
4. Build and run the app (⌘R).
5. Create a profile with your App Store Connect API credentials (Issuer ID, Key ID, and `.p8` private key).
6. Select an app from the sidebar. The editor opens with a **Text** / **Screenshots** tab switch at the top.

## Architecture

```
Appstoreconnect/
├── Models/             # API response models, screenshot sync types + folder scanner
├── ViewModels/         # Business logic (profile, app selection, text editor, screenshots)
├── Views/              # SwiftUI views (text editor, screenshots, merge sheets, pending list)
├── Services/           # API client, JWT signing, Keychain, Gemini AI, JSON import/export
└── Helpers/            # Locale codes, flag emoji, avatar generation
```

Built with **SwiftUI** and **Swift Concurrency** (async/await). JWT tokens are generated locally using **CryptoKit** (ES256). Screenshot uploads follow App Store Connect's reservation → chunk PUT → commit → reorder flow, with post-commit polling to wait for Apple's asset pipeline to reach `COMPLETE` state before declaring a locale done.

## Documentation

- **[File & Folder Formats](docs/FILE_FORMATS.md)**: how to name folders and files for screenshots, app previews, header & search results assets, and the text metadata JSON. Start here before your first upload.
- **[User Guide](GUIDE.md)**: setup, every screen, syncing modes and troubleshooting.

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for how to build the project and what to include in a PR.

## Privacy

The app talks only to Apple: the App Store Connect API, plus the public iTunes Search and App Store search-suggestion endpoints for ASO rankings and ratings (and, if you enable it, Google's Gemini API). The pre-check in Check & Submit also opens the support, marketing and privacy links from your own metadata to see whether they work. There is no analytics, no telemetry and no server of ours in between. Your API keys stay in your macOS Keychain.

## License

[MIT](LICENSE) © 2026 Kolisnyk9
