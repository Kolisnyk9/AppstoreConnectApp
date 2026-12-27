import SwiftUI
import AppKit

enum GuideTopic: String, CaseIterable, Identifiable {
    case gettingStarted, starterKit, text, screenshots, previews, header, assets, reviews, aso, shortcuts, troubleshooting
    var id: String { rawValue }

    var title: String {
        switch self {
        case .gettingStarted: return "Getting started"
        case .starterKit: return "Starter kit"
        case .text: return "Text & JSON import"
        case .screenshots: return "Screenshots folder"
        case .previews: return "App Previews folder"
        case .header: return "Header & Search folder"
        case .assets: return "Asset Library statuses"
        case .reviews: return "Ratings & Reviews"
        case .aso: return "ASO keywords"
        case .shortcuts: return "Keyboard shortcuts"
        case .troubleshooting: return "Troubleshooting"
        }
    }

    var icon: String {
        switch self {
        case .gettingStarted: return "flag.checkered"
        case .starterKit: return "shippingbox"
        case .text: return "curlybraces"
        case .screenshots: return "photo.stack"
        case .previews: return "film.stack"
        case .header: return "rectangle.inset.topleft.filled"
        case .assets: return "photo.on.rectangle.angled"
        case .reviews: return "star.bubble"
        case .aso: return "chart.line.uptrend.xyaxis"
        case .shortcuts: return "command"
        case .troubleshooting: return "wrench.and.screwdriver"
        }
    }

    var group: String {
        switch self {
        case .gettingStarted, .starterKit: return "START HERE"
        case .text, .screenshots, .previews, .header: return "PREPARING DATA"
        case .assets, .reviews, .aso: return "SECTIONS"
        case .shortcuts, .troubleshooting: return "REFERENCE"
        }
    }
}

/// In-app manual: what to prepare, how folders and JSON must look, and a one-click starter kit.
struct GuideView: View {
    @Binding var topic: GuideTopic
    /// When an app is open, the starter kit and JSON template use its real locales and text.
    var editorVM: LocalizationEditorViewModel?
    var appName: String?
    var onClose: (() -> Void)?

    @State private var starterKitResult: String?
    @State private var starterKitError: String?

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(appName: "Help", title: "Guide", subtitle: "Everything a new user needs: setup, file formats and folder layouts.") {
                if let onClose {
                    IconButton(systemImage: "xmark", help: "Close guide (Esc)", action: onClose)
                        .keyboardShortcut(.cancelAction)
                }
            }
            HStack(spacing: 0) {
                topicList
                    .frame(width: 230)
                AppColors.divider.frame(width: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        content
                    }
                    .frame(maxWidth: 760, alignment: .leading)
                    .padding(28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .id(topic)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColors.windowBg)
    }

    // MARK: - Topic list

    private var topicList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(Set(GuideTopic.allCases.map(\.group))).sorted(by: groupOrder), id: \.self) { group in
                    Text(group)
                        .font(.caption2.bold())
                        .foregroundStyle(AppColors.textTertiary)
                        .padding(.horizontal, 12)
                        .padding(.top, 14)
                        .padding(.bottom, 4)
                    ForEach(GuideTopic.allCases.filter { $0.group == group }) { item in
                        Button { topic = item } label: {
                            HStack(spacing: 10) {
                                Image(systemName: item.icon)
                                    .font(.callout)
                                    .foregroundStyle(topic == item ? AppColors.selectedBlue : AppColors.textTertiary)
                                    .frame(width: 20)
                                Text(item.title)
                                    .font(.callout.weight(topic == item ? .semibold : .regular))
                                    .foregroundStyle(topic == item ? AppColors.textPrimary : AppColors.textSecondary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(topic == item ? AppColors.selectedBlue.opacity(0.2) : Color.clear)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(8)
        }
        .background(AppColors.sidebarBg)
    }

    private func groupOrder(_ a: String, _ b: String) -> Bool {
        let order = GuideTopic.allCases.map(\.group)
        return (order.firstIndex(of: a) ?? 0) < (order.firstIndex(of: b) ?? 0)
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        Label(topic.title, systemImage: topic.icon)
            .font(.title2.bold())
            .foregroundStyle(AppColors.textPrimary)

        switch topic {
        case .gettingStarted: gettingStarted
        case .starterKit: starterKit
        case .text: textTopic
        case .screenshots: screenshotsTopic
        case .previews: previewsTopic
        case .header: headerTopic
        case .assets: assetsTopic
        case .reviews: reviewsTopic
        case .aso: asoTopic
        case .shortcuts: shortcutsTopic
        case .troubleshooting: troubleshootingTopic
        }
    }

    // MARK: Getting started

    @ViewBuilder
    private var gettingStarted: some View {
        GuideText("The app talks to Apple through an App Store Connect API key. You create the key once, add it as a profile, and every app on that team becomes available.")

        GuideSection("1. Create an API key") {
            GuideSteps([
                "Open App Store Connect → Users and Access → Integrations → App Store Connect API.",
                "Click + (Generate API Key). Give it a name and the App Manager role (Admin also works).",
                "Download the .p8 private key file. Apple lets you download it only once, so keep it safe.",
                "Note the Issuer ID (top of the page) and the Key ID (next to your key).",
            ])
            Button {
                NSWorkspace.shared.open(URL(string: "https://appstoreconnect.apple.com/access/integrations/api")!)
            } label: {
                Label("Open API keys page", systemImage: "arrow.up.right.square")
            }
            .buttonStyle(.bordered)
        }

        GuideSection("2. Add a profile") {
            GuideSteps([
                "Click Add Profile at the bottom of the sidebar.",
                "Enter a name (e.g. your team), the Issuer ID and the Key ID.",
                "Browse… to the .p8 file, or paste its contents including the BEGIN/END lines.",
                "Create. Credentials go to the macOS Keychain, never to a plain file.",
            ])
        }

        GuideSection("3. Pick an app and work by section") {
            GuideTable(rows: [
                ("Text & Localizations", "Edit name, subtitle, keywords, description, What's New, URLs for every language. Import from JSON."),
                ("Screenshots", "Upload a whole folder of screenshots for every language at once."),
                ("App Previews", "Same for preview videos."),
                ("Header & Search", "Creative assets for the product page header and search results, per language."),
                ("Asset Library", "Browse everything uploaded, including assets not yet submitted for review."),
                ("Ratings & Reviews", "Ratings per country, reply to reviews."),
                ("ASO", "Track keyword rankings per country."),
                ("Check & Submit", "Attach a build, check that nothing is missing, submit for review and release."),
            ])
        }

        GuideCallout(icon: "lightbulb", text: "Fastest start: open the Starter kit topic and create a folder with everything named correctly.") {
            Button("Open Starter kit") { topic = .starterKit }
                .buttonStyle(.plain)
                .foregroundStyle(AppColors.selectedBlue)
        }
    }

    // MARK: Starter kit

    @ViewBuilder
    private var starterKit: some View {
        GuideText("Creates a folder laid out exactly the way this app expects: a JSON file for text, and one folder per language for screenshots and previews. Each language folder contains a note with the exact file names and pixel sizes.")

        let hasApp = (editorVM?.allLocales.isEmpty == false)
        GuideCallout(
            icon: hasApp ? "checkmark.seal" : "info.circle",
            text: hasApp
                ? "Tailored to \(appName ?? "the open app"): \(StarterKitService.localeFolders(for: editorVM?.allLocales ?? []).count) language folders, and localizations.json pre-filled with its current text."
                : "No app is open, so the kit uses an English + German example. Open an app first to get its real languages and current text."
        )

        GuideCode(starterKitTree, copyable: false)

        HStack(spacing: 10) {
            Button {
                createStarterKit()
            } label: {
                Label("Create starter kit…", systemImage: "shippingbox")
            }
            .buttonStyle(.borderedProminent)
            if let starterKitResult {
                Label(starterKitResult, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(AppColors.activeGreen)
            }
            if let starterKitError {
                Label(starterKitError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(AppColors.warningOrange)
            }
        }

        GuideSection("Then") {
            GuideSteps([
                "Edit localizations.json → Text & Localizations → Import / Export → Import → Load from File → Apply → Save Changes.",
                "Drop screenshots into screenshots/<language>/ → Screenshots → Browse… → pick the screenshots folder → Sync All.",
                "Drop videos into previews/<language>/ → App Previews → Browse… → pick the previews folder → Sync All.",
                "Drop header.mp4 / search.mp4 into creative/<language>/ → Header & Search → Browse… → pick the creative folder → Upload.",
            ])
        }
    }

    private var starterKitTree: String {
        let folders = StarterKitService.localeFolders(for: editorVM?.allLocales.isEmpty == false ? editorVM!.allLocales : ["en-US", "de-DE"])
        var lines = ["\(StarterKitService.folderName)/", "├── README.md", "├── localizations.json", "├── screenshots/"]
        for (i, folder) in folders.prefix(4).enumerated() {
            let last = i == min(folders.count, 4) - 1 && folders.count <= 4
            lines.append("│   \(last ? "└──" : "├──") \(folder)/")
        }
        if folders.count > 4 { lines.append("│   └── … \(folders.count - 4) more") }
        lines.append("├── previews/")
        lines.append("│   └── (same language folders)")
        lines.append("└── creative/              header & search results")
        lines.append("    └── (same language folders)")
        return lines.joined(separator: "\n")
    }

    private func createStarterKit() {
        starterKitResult = nil
        starterKitError = nil
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Create Here"
        panel.message = "Choose where to create \"\(StarterKitService.folderName)\""
        guard panel.runModal() == .OK, let parent = panel.url else { return }

        let contents: StarterKitService.Contents
        if let editorVM, !editorVM.allLocales.isEmpty {
            contents = .init(
                appName: appName,
                platform: editorVM.platform,
                locales: editorVM.allLocales,
                localizationsJSON: JSONImportExportService.exportJSON(localizations: editorVM.localizations, appInfo: editorVM.appInfoLocalizations)
            )
        } else {
            contents = StarterKitService.sampleContents()
        }

        do {
            let root = try StarterKitService.create(in: parent, contents: contents)
            starterKitResult = "Created \(root.lastPathComponent)"
            NSWorkspace.shared.activateFileViewerSelecting([root])
        } catch {
            starterKitError = error.localizedDescription
        }
    }

    // MARK: Text

    @ViewBuilder
    private var textTopic: some View {
        GuideText("Fill every language at once from one JSON file. Open Text & Localizations → Import / Export (square-and-arrow icon) → Import, paste or Load from File, review the preview, Apply, then Save Changes.")

        GuideSection("File structure") {
            GuideCode(Self.jsonExample)
        }

        GuideSection("Fields") {
            GuideTable(header: ("JSON key", "Limit · notes"), rows: [
                ("name", "30 · App name (App Information)"),
                ("subtitle", "30 · App Information"),
                ("keywords", "100 · comma-separated, no spaces needed"),
                ("promotionalText", "170 · can change without a new version"),
                ("description", "4000"),
                ("whatsNew", "4000 · release notes"),
                ("supportUrl", "required by Apple"),
                ("marketingUrl", "optional"),
                ("privacyPolicyUrl", "App Information"),
                ("privacyChoicesUrl", "App Information, optional"),
            ], monospacedKeys: true)
        }

        GuideSection("Rules") {
            GuideBullets([
                "Top-level key must be \"localizations\"; inside it, one object per locale code (en-US, de-DE, ja, zh-Hans …).",
                "Every field is optional. Leave a field out and its current value stays unchanged.",
                "Locales that don't exist on the version are skipped. Add them first with the + button.",
                "Anything over its character limit blocks the import, and the error names the locale and field.",
                "Imported fields are highlighted green until you Save Changes.",
            ])
        }

        GuideCallout(icon: "lightbulb", text: "Best template: Export from the same sheet. It contains your current text for every language, ready to edit and re-import.")
    }

    static let jsonExample = """
    {
      "localizations": {
        "en-US": {
          "name": "My App",
          "subtitle": "The short pitch",
          "keywords": "planner,habits,focus",
          "promotionalText": "Now with widgets!",
          "description": "Full description…",
          "whatsNew": "Bug fixes and improvements.",
          "supportUrl": "https://example.com/support",
          "marketingUrl": "https://example.com",
          "privacyPolicyUrl": "https://example.com/privacy",
          "privacyChoicesUrl": "https://example.com/choices"
        },
        "de-DE": {
          "name": "Meine App",
          "whatsNew": "Fehlerbehebungen."
        }
      }
    }
    """

    // MARK: Screenshots

    @ViewBuilder
    private var screenshotsTopic: some View {
        GuideText("Point the Screenshots section at one root folder. Each subfolder is a language; file names decide the device and the position.")

        GuideSection("Folder layout") {
            GuideCode("""
            screenshots/
            ├── en/                 ← used for en-US, en-GB, en-AU, en-CA
            │   ├── screen_1.png        iPhone, position 1
            │   ├── screen_2.png        iPhone, position 2
            │   ├── screen_1_ipad.png   iPad, position 1
            │   └── screen_1_mac.png    Mac (macOS apps only)
            ├── de-DE/
            │   └── screen_1.png …
            └── ja/
                └── screen_1.png …
            """, copyable: false)
        }

        GuideSection("File names and sizes") {
            GuideTable(header: ("File", "Device · accepted size (px)"), rows: [
                ("screen_N.png", "iPhone 6.9\" · 1320×2868 or 1290×2796 (or landscape)"),
                ("screen_N_duo.png", "iPhone Duo · 2007×2853 inner or 1398×2034 outer (or landscape)"),
                ("screen_N_ipad.png", "iPad 13\" · 2064×2752 or 2048×2732 (or landscape)"),
                ("screen_N_mac.png", "Mac · 1280×800, 1440×900, 2560×1600 or 2880×1800"),
            ], monospacedKeys: true)
        }

        GuideSection("Rules") {
            GuideBullets([
                "Folder names are App Store locale codes: de-DE, fr-FR, es-MX, pt-BR, ja, ko, zh-Hans, zh-Hant …",
                "en is special: one folder fills all four English storefronts.",
                "N is the position (1–10). Gaps close up: 1, 3, 5 upload as positions 1, 2, 3.",
                "PNG or JPG. Wrong pixel sizes are rejected by Apple and appear as Problems, which Fix Problems re-uploads.",
                "If a language already has screenshots, you choose per slot whether to keep or replace them (Merge…).",
            ])
        }
    }

    // MARK: Previews

    @ViewBuilder
    private var previewsTopic: some View {
        GuideText("Same idea as screenshots: one root folder, one subfolder per language, names pick the device and slot.")

        GuideSection("Folder layout") {
            GuideCode("""
            previews/
            ├── en/
            │   ├── video.mp4           iPhone, slot 1
            │   ├── video_2.mp4         iPhone, slot 2
            │   ├── video_ipad.mp4      iPad, slot 1
            │   └── video_mac.mp4       Mac (macOS apps only)
            └── de-DE/
                └── video.mp4
            """, copyable: false)
        }

        GuideSection("File names and specs") {
            GuideTable(header: ("File", "Device · accepted size (px)"), rows: [
                ("video.mp4, video_2.mp4, video_3.mp4", "iPhone 6.9\" · 886×1920 or 1920×886"),
                ("video_ipad.mp4 …", "iPad 13\" · 1200×1600 or 900×1200 (or landscape)"),
                ("video_mac.mp4 …", "Mac · 1920×1080"),
            ], monospacedKeys: true)
            GuideBullets([
                "15–30 seconds, at most 500 MB; .mp4, .mov or .m4v.",
                "At most 3 videos per device. Higher numbers are ignored.",
                "Files outside the spec get a warning badge, but Apple makes the final call.",
                "After upload Apple transcodes the video. It shows as processing until done, and Add for Review waits for it.",
            ])
        }
    }

    // MARK: Header & Search Results

    @ViewBuilder
    private var headerTopic: some View {
        GuideText("Creative assets for iOS 27 and iPadOS 27: a Header at the top of the product page and a Search Results asset shown in App Store search. Each is one video or image per language. Both can live in the same folder. Open Header & Search, pick the placement at the top, Browse… to the folder, then Upload.")

        GuideSection("Folder layout") {
            GuideCode("""
            creative/
            ├── en-US/
            │   ├── header.mp4          Header video
            │   ├── header_poster.png   frame shown before it plays (optional)
            │   ├── search.mp4          Search Results video
            │   └── search_poster.png   (optional)
            ├── de-DE/
            │   ├── header.png          Header image (when there's no header.mp4)
            │   └── search.png          Search Results image
            └── ja/ …
            """, copyable: false)
        }

        GuideSection("Specs") {
            GuideTable(header: ("Placement", "Accepted size (px)"), rows: [
                ("Header video", "3840×1646 (21:9)"),
                ("Header image", "3840×1646 (21:9), or 5244×2950 (16:9, PNG)"),
                ("Search video", "3:2, from 1920×1280 to 3840×2560"),
                ("Search image", "3:2, from 1920×1280 to 3840×2560, or 5244×2950 (16:9, PNG)"),
                ("Video", "5–30 s, 30 or 60 fps, .mp4 / .mov / .m4v; loops"),
            ])
        }

        GuideSection("How it works") {
            GuideBullets([
                "Folder names are locale codes (en-US, de-DE …); en fills all English storefronts. Folders for languages not on the version are listed and skipped.",
                "A video wins over an image. Put a poster next to it (header_poster.png / search_poster.png) and the app finds the matching frame and sends it as the poster frame.",
                "Identical files are uploaded once and attached to every language that uses them.",
                "Where a language already has an asset, the new one is attached first and the old one detached; the old file stays in the Asset Library.",
                "Assets are reviewed with the version, so they go live when the version is approved.",
                "Only the version in Prepare for Submission can be changed.",
            ])
        }
    }

    // MARK: Assets

    @ViewBuilder
    private var assetsTopic: some View {
        GuideText("The Asset Library shows every image and video Apple stores for the app: live, in review, archived, and uploaded-but-never-submitted. Click any asset for details and where it's used. The ruler button lists Apple's accepted sizes.")
        VStack(alignment: .leading, spacing: 14) {
            ForEach(AssetStatus.allCases.filter { $0 != .other }) { status in
                StatusExplanationRow(status: status)
                    .cardStyle(padding: 14)
            }
        }
        GuideCallout(icon: "info.circle", text: "Apple hasn't published the upload part of this API yet, so the library is read-only here. Upload new creative assets in App Store Connect.")
    }

    // MARK: Reviews

    @ViewBuilder
    private var reviewsTopic: some View {
        GuideBullets([
            "Countries on the left show total ratings, including star-only ratings without text, and the average.",
            "A blue +N means new ratings since yesterday.",
            "Select a country to see its 1–5★ breakdown.",
            "Filter written reviews by date, stars or text; Needs reply shows only reviews without your response.",
            "Reply, edit or delete responses inline. The API key needs Admin, App Manager or Marketing.",
        ])
    }

    // MARK: ASO

    @ViewBuilder
    private var asoTopic: some View {
        GuideText("Three modes, switched at the top of ASO. The market strip picks the country, and with it the language whose keyword field you're working on.")
        GuideTable(rows: [
            ("Track", "Where the app ranks for each keyword, plus popularity and difficulty. Re-checked automatically once a day while you open ASO."),
            ("Optimize", "Every tracked keyword and idea gets an opportunity score (popularity × beatable competition × room to climb). Checked terms are packed into the best 100-character field, then Save writes it to the version in Prepare for Submission."),
            ("History", "The keyword field of each past version, a before/after comparison of average ranks, and a verdict for every keyword."),
        ])
        GuideSection("How the field is built") {
            GuideBullets([
                "Phrases are split into single words; Apple combines words from title, subtitle and keywords.",
                "Words already in the title or subtitle are dropped (singular and plural both count).",
                "Filler words (app, free, the, and, …) and plural duplicates are dropped.",
                "Commas without spaces, filled to 100 characters by value per character.",
            ])
        }
        GuideSection("Verdicts") {
            GuideTable(rows: [
                ("Great", "Top 3, or top 10 for a term people search. Always kept in the proposed field."),
                ("Good", "Top 10 with low search, or #11–30 for a searched term."),
                ("Weak", "Ranks, but far down. Keep only if central to the app."),
                ("Bad", "Nobody searches it, or not ranking. Always left out of the proposed field."),
                ("Too new", "Live less than a week; ranks need 1–2 weeks to settle."),
            ])
            GuideText("Verdicts are suggested from data; click any badge to set your own.")
        }
        GuideSection("Adding keywords") {
            GuideBullets([
                "Type terms separated by commas, or use Paste to drop in your App Store Connect keyword string as-is.",
                "Commas, semicolons, tabs and line breaks all separate terms.",
                "The keyword field limit is 100 characters per language.",
            ])
            GuideCode("habit tracker,daily planner,focus timer,routine")
        }
    }

    // MARK: Shortcuts

    @ViewBuilder
    private var shortcutsTopic: some View {
        GuideTable(header: ("Keys", "Action"), rows: [
            ("⌘1 … ⌘8", "Text, Screenshots, App Previews, Header & Search, Asset Library, Ratings & Reviews, ASO, Check & Submit"),
            ("⇧⌘O", "Switch app"),
            ("⌘?", "Open this guide"),
            ("Esc", "Close the guide"),
        ], monospacedKeys: true)
    }

    // MARK: Troubleshooting

    @ViewBuilder
    private var troubleshootingTopic: some View {
        GuideTable(header: ("Problem", "What to do"), rows: [
            ("HTTP 401 / 403", "Check Issuer ID, Key ID and the .p8 contents. Make sure the key's role is App Manager or Admin."),
            ("No apps found", "The key's team has no apps, or the role can't see them."),
            ("No editable version", "Create a new version in App Store Connect (Prepare for Submission)."),
            ("HTTP 409 on save", "That field can't change in the current state (e.g. name while in review). The rest is still saved."),
            ("HTTP 429 rate limit", "Apple's hourly quota. Wait ~15 minutes and retry."),
            ("Screenshots \"dimensions wrong\"", "Screenshots → Delete Legacy removes files stuck in old slots."),
            ("\"Uploads still in progress\"", "Screenshots → Still processing shows what's stuck; Fix Problems re-uploads it."),
            ("Pasted folder path fails", "The app is sandboxed: pick the folder once with Browse…."),
        ])
    }
}

// MARK: - Guide building blocks

private struct GuideText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text)
            .font(.body)
            .foregroundStyle(AppColors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct GuideSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .foregroundStyle(AppColors.textPrimary)
            content()
        }
        .padding(.top, 4)
    }
}

private struct GuideSteps: View {
    let steps: [String]
    init(_ steps: [String]) { self.steps = steps }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(index + 1)")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(AppColors.selectedBlue)
                        .frame(width: 20, height: 20)
                        .background(AppColors.selectedBlue.opacity(0.15))
                        .clipShape(Circle())
                    Text(step)
                        .font(.callout)
                        .foregroundStyle(AppColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct GuideBullets: View {
    let items: [String]
    init(_ items: [String]) { self.items = items }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(items, id: \.self) { item in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("•").foregroundStyle(AppColors.textTertiary)
                    Text(item)
                        .font(.callout)
                        .foregroundStyle(AppColors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct GuideCode: View {
    let code: String
    var copyable = true
    @State private var copied = false

    init(_ code: String, copyable: Bool = true) {
        self.code = code
        self.copyable = copyable
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(code)
                .font(.system(.callout, design: .monospaced))
                .foregroundStyle(AppColors.textPrimary)
                .textSelection(.enabled)
                .padding(14)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AppColors.inputBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.divider, lineWidth: 1))
        .overlay(alignment: .topTrailing) {
            if copyable {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(copied ? AppColors.activeGreen : AppColors.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AppColors.cardBg)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(8)
            }
        }
    }
}

private struct GuideTable: View {
    var header: (String, String)?
    let rows: [(String, String)]
    var monospacedKeys = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let header {
                row(header.0, header.1, isHeader: true)
                AppColors.divider.frame(height: 1)
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { index, item in
                row(item.0, item.1, isHeader: false)
                if index < rows.count - 1 { AppColors.divider.frame(height: 1) }
            }
        }
        .background(AppColors.cardBg)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ key: String, _ value: String, isHeader: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(key)
                .font(isHeader ? .caption.bold() : (monospacedKeys ? .system(.callout, design: .monospaced) : .callout.weight(.semibold)))
                .foregroundStyle(isHeader ? AppColors.textTertiary : AppColors.textPrimary)
                .frame(width: 220, alignment: .leading)
                .textSelection(.enabled)
            Text(value)
                .font(isHeader ? .caption.bold() : .callout)
                .foregroundStyle(isHeader ? AppColors.textTertiary : AppColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

private struct GuideCallout<Action: View>: View {
    let icon: String
    let text: String
    @ViewBuilder var action: () -> Action

    init(icon: String, text: String, @ViewBuilder action: @escaping () -> Action = { EmptyView() }) {
        self.icon = icon
        self.text = text
        self.action = action
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(AppColors.selectedBlue)
            VStack(alignment: .leading, spacing: 6) {
                Text(text)
                    .font(.callout)
                    .foregroundStyle(AppColors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                action()
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(AppColors.selectedBlue.opacity(0.08))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(AppColors.selectedBlue.opacity(0.25), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
