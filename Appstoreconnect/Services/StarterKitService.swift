import Foundation

/// Writes a ready-to-fill folder that matches what the Text import, Screenshots and App Previews
/// screens expect, so a new user starts from correct names instead of reading rules first.
///
/// With an app selected, locale folders mirror that app's real localizations (the four English
/// storefronts collapse into the `en` fan-out folder) and `localizations.json` is a live export of
/// its current text. Without one, it falls back to a small English + German example.
enum StarterKitService {
    static let folderName = "App Store Starter Kit"

    struct Contents {
        var appName: String?
        var platform: AppPlatform
        var locales: [String]
        var localizationsJSON: String
    }

    static func sampleContents() -> Contents {
        Contents(appName: nil, platform: .ios, locales: ["en-US", "de-DE"], localizationsJSON: sampleJSON)
    }

    /// Creates `<parent>/App Store Starter Kit` (suffixing a number if it exists) and returns its URL.
    static func create(in parent: URL, contents: Contents) throws -> URL {
        let fm = FileManager.default
        var root = parent.appendingPathComponent(folderName, isDirectory: true)
        var suffix = 2
        while fm.fileExists(atPath: root.path) {
            root = parent.appendingPathComponent("\(folderName) \(suffix)", isDirectory: true)
            suffix += 1
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)

        try write(readme(contents), to: root.appendingPathComponent("README.md"))
        try write(contents.localizationsJSON, to: root.appendingPathComponent("localizations.json"))

        let folders = localeFolders(for: contents.locales)
        for (kind, note) in [("screenshots", screenshotNote(contents.platform)), ("previews", previewNote(contents.platform)), ("creative", creativeNote)] {
            let base = root.appendingPathComponent(kind, isDirectory: true)
            try fm.createDirectory(at: base, withIntermediateDirectories: true)
            for folder in folders {
                let dir = base.appendingPathComponent(folder, isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try write(note(folder), to: dir.appendingPathComponent("PUT_FILES_HERE.txt"))
            }
        }
        return root
    }

    /// Locale codes → folder names. All English storefronts share the `en` fan-out folder.
    static func localeFolders(for locales: [String]) -> [String] {
        let fanOut = Set(ScreenshotFolderMap.fanOut.values.flatMap { $0 })
        var folders: [String] = []
        if locales.contains(where: { fanOut.contains($0) }) { folders.append("en") }
        folders += locales.filter { !fanOut.contains($0) }.sorted()
        return folders
    }

    // MARK: - File contents

    private static func write(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func screenshotNote(_ platform: AppPlatform) -> (String) -> String {
        { folder in
            var lines = ["Screenshots for: \(folder == "en" ? "en (used for en-US, en-GB, en-AU, en-CA)" : folder)", ""]
            if platform == .macOS {
                lines += [
                    "Mac (1280×800, 1440×900, 2560×1600 or 2880×1800):",
                    "  screen_1_mac.png, screen_2_mac.png, … screen_10_mac.png",
                ]
            } else {
                lines += [
                    "iPhone 6.9\" (1320×2868 or 1290×2796, portrait or landscape):",
                    "  screen_1.png, screen_2.png, … screen_10.png",
                    "",
                    "iPad 13\" (2064×2752 or 2048×2732, portrait or landscape):",
                    "  screen_1_ipad.png, screen_2_ipad.png, … screen_10_ipad.png",
                ]
            }
            lines += ["", "The number is the position on the App Store. PNG or JPG. Delete this file when done (optional)."]
            return lines.joined(separator: "\n") + "\n"
        }
    }

    private static func previewNote(_ platform: AppPlatform) -> (String) -> String {
        { folder in
            var lines = ["App Previews for: \(folder == "en" ? "en (used for en-US, en-GB, en-AU, en-CA)" : folder)", ""]
            if platform == .macOS {
                lines += ["Mac (1920×1080):", "  video_mac.mp4, video_2_mac.mp4, video_3_mac.mp4"]
            } else {
                lines += [
                    "iPhone 6.9\" (886×1920 portrait or 1920×886 landscape):",
                    "  video.mp4, video_2.mp4, video_3.mp4",
                    "",
                    "iPad 13\" (1200×1600 or 900×1200, portrait or landscape):",
                    "  video_ipad.mp4, video_2_ipad.mp4, video_3_ipad.mp4",
                ]
            }
            lines += ["", "15–30 seconds, at most 500 MB, .mp4 / .mov / .m4v. Max 3 per device."]
            return lines.joined(separator: "\n") + "\n"
        }
    }

    private static let creativeNote: (String) -> String = { folder in
        """
        Header & Search Results for: \(folder == "en" ? "en (used for en-US, en-GB, en-AU, en-CA)" : folder)

        Header (top of the product page):
          header.mp4          3840×1646, 5–30 s, 30 or 60 fps   (or header.png: 3840×1646 or 5244×2950)
          header_poster.png   optional: the frame shown before the video plays

        Search Results (App Store search):
          search.mp4          3:2, 1920×1280 to 3840×2560        (or search.png, same sizes or 5244×2950)
          search_poster.png   optional

        Either placement can be left out. iOS 27 / iPadOS 27 and later.

        """
    }

    private static func readme(_ contents: Contents) -> String {
        let folders = localeFolders(for: contents.locales)
        let title = contents.appName.map { "Starter kit for \($0)" } ?? "App Store starter kit"
        return """
        # \(title)

        This folder is laid out exactly the way the app expects. Fill it in, then point the app at it.

        ```
        \(folderName)/
        ├── localizations.json      → Text & Localizations › Import / Export › Import
        ├── screenshots/            → Screenshots › Browse… (pick this folder)
        │   \(folders.prefix(3).map { "├── \($0)/" }.joined(separator: "\n│   "))
        │   └── …
        ├── previews/               → App Previews › Browse… (pick this folder)
        │   └── (same locale folders)
        └── creative/               → Header & Search › Browse… (pick this folder)
            └── (same locale folders)
        ```

        ## 1. Text — localizations.json
        Edit the values and import. Every field is optional: leave a field out and it stays unchanged.
        Limits: name 30, subtitle 30, keywords 100, promotionalText 170, description 4000, whatsNew 4000.

        ## 2. Screenshots
        One folder per locale. `en` is shared by en-US, en-GB, en-AU and en-CA.
        iPhone: `screen_1.png` … · iPad: `screen_1_ipad.png` … · Mac: `screen_1_mac.png` …
        The number is the position on the App Store.

        ## 3. App Previews
        Same locale folders. iPhone: `video.mp4`, `video_2.mp4`, `video_3.mp4` · iPad: `video_ipad.mp4` … · Mac: `video_mac.mp4` …
        15–30 seconds, at most 500 MB.

        ## 4. Header & Search Results (iOS 27+)
        Same locale folders. `header.mp4` (3840×1646) and/or `search.mp4` (3:2), each with an optional `_poster.png`.
        Images work too: `header.png`, `search.png`.

        Each locale folder contains PUT_FILES_HERE.txt with the exact names and sizes. Empty folders are skipped.
        """ + "\n"
    }

    private static let sampleJSON = """
    {
      "app": {
        "primaryCategory": "PRODUCTIVITY",
        "secondaryCategory": "LIFESTYLE",
        "contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT",
        "copyright": "2026 Your Name",
        "releaseType": "AFTER_APPROVAL",
        "ageRating": {
          "violenceCartoonOrFantasy": "NONE",
          "profanityOrCrudeHumor": "NONE",
          "gambling": false,
          "unrestrictedWebAccess": false
        }
      },
      "localizations": {
        "en-US": {
          "name": "My App",
          "subtitle": "The short pitch, max 30",
          "keywords": "planner,habits,focus,routine",
          "promotionalText": "Can change any time without a new version.",
          "description": "The full description shown on your product page.",
          "whatsNew": "Bug fixes and improvements.",
          "supportUrl": "https://example.com/support",
          "marketingUrl": "https://example.com",
          "privacyPolicyUrl": "https://example.com/privacy",
          "privacyChoicesUrl": "https://example.com/privacy-choices"
        },
        "de-DE": {
          "name": "Meine App",
          "subtitle": "Kurz und prägnant",
          "keywords": "planer,gewohnheiten,fokus",
          "whatsNew": "Fehlerbehebungen und Verbesserungen."
        }
      }
    }
    """
}
