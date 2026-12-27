import Foundation
import AVFoundation

// MARK: - Preview Types

/// App Preview slots we upload to. Mirrors `ScreenshotDisplayType`: the iPhone slot is the unsuffixed
/// default, `_ipad` / `_mac` filename suffixes select the others.
enum PreviewDisplayType: String, Sendable, CaseIterable {
    case iphone67 = "IPHONE_67"              // ASC "6.9" slot — accepts 886×1920 portrait / 1920×886 landscape
    case ipadPro129 = "IPAD_PRO_3GEN_129"    // iPad 13" slot — accepts 1200×1600, 900×1200 (and landscape)
    case mac = "DESKTOP"                     // Mac slot — accepts 1920×1080

    /// ASC caps each preview set at three videos.
    static let maxPerSet = 3

    var platform: AppPlatform { self == .mac ? .macOS : .ios }

    static func all(for platform: AppPlatform) -> [PreviewDisplayType] {
        allCases.filter { $0.platform == platform }
    }

    var label: String {
        switch self {
        case .iphone67: return "iPhone 6.9\""
        case .ipadPro129: return "iPad 13\""
        case .mac: return "Mac"
        }
    }

    var iconName: String {
        switch self {
        case .iphone67: return "iphone"
        case .ipadPro129: return "ipad"
        case .mac: return "macwindow"
        }
    }

    var fileSuffix: String? {
        switch self {
        case .iphone67: return nil
        case .ipadPro129: return "_ipad"
        case .mac: return "_mac"
        }
    }

    /// Pixel sizes Apple accepts for this slot, portrait and landscape.
    var acceptedSizes: [(width: Int, height: Int)] {
        switch self {
        case .iphone67: return [(886, 1920), (1920, 886)]
        case .ipadPro129: return [(1200, 1600), (1600, 1200), (900, 1200), (1200, 900)]
        case .mac: return [(1920, 1080)]
        }
    }
}

// MARK: - Local Preview File

struct LocalPreview: Sendable, Identifiable {
    let id: String  // "<locale>|<device>|<slot>"
    let locale: String
    let device: PreviewDisplayType
    let slot: Int
    let fileURL: URL
    let fileName: String
    let fileSize: Int
    var width: Int?
    var height: Int?
    var durationSeconds: Double?

    var mimeType: String? {
        switch fileURL.pathExtension.lowercased() {
        case "mp4": return "video/mp4"
        case "mov": return "video/quicktime"
        case "m4v": return "video/x-m4v"
        default: return nil
        }
    }

    /// Apple's App Preview rules: 15–30 seconds, one of the slot's accepted resolutions, at most 500 MB.
    /// These are warnings rather than blockers — ASC is the final judge and its rules do shift.
    var validationWarnings: [String] {
        var out: [String] = []
        if let w = width, let h = height,
           !device.acceptedSizes.contains(where: { $0.width == w && $0.height == h }) {
            let accepted = device.acceptedSizes.map { "\($0.width)×\($0.height)" }.joined(separator: ", ")
            out.append("\(w)×\(h) not accepted for \(device.label) (expects \(accepted))")
        }
        if let d = durationSeconds, d < 15 || d > 30.5 {
            out.append(String(format: "%.1fs long — previews must be 15–30s", d))
        }
        if fileSize > 500 * 1024 * 1024 {
            out.append("larger than 500 MB")
        }
        return out
    }

    var summary: String {
        var parts: [String] = []
        if let w = width, let h = height { parts.append("\(w)×\(h)") }
        if let d = durationSeconds { parts.append(String(format: "%.0fs", d)) }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file))
        return parts.joined(separator: " · ")
    }
}

// MARK: - Scanner

enum PreviewScanner {
    private static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]

    /// Scan a root folder of per-locale subfolders (`en-GB`, `de-DE`, …). Inside each, parse
    /// `video.mp4` (iPhone slot 1), `video_<N>.mp4` (iPhone slot N), and the `_ipad` / `_mac` suffixed
    /// variants (`video_ipad.mp4`, `video_2_mac.mov`). Folder names follow `ScreenshotFolderMap`, so an
    /// `en` folder fans out to every English locale.
    ///
    /// Each locale, device and slot takes one file. When two compete, a folder named after the locale
    /// beats a fan-out folder, then the first file name wins; the rest are returned in `skipped`.
    static func scan(rootFolder: URL, knownASCLocales: Set<String>, platform: AppPlatform) async throws -> (files: [String: [LocalPreview]], skipped: [String]) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: rootFolder.path, isDirectory: &isDir), isDir.boolValue else {
            throw ScreenshotScannerError.notADirectory(rootFolder)
        }

        let subfolders: [URL]
        do {
            subfolders = try FileManager.default
                .contentsOfDirectory(at: rootFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        } catch {
            throw ScreenshotScannerError.readFailed(rootFolder, error)
        }

        var parsedByFolder: [(locales: [String], files: [LocalPreview], isFanOut: Bool)] = []
        for folder in subfolders {
            let targetLocales = ScreenshotFolderMap.locales(for: folder.lastPathComponent)
                .filter { knownASCLocales.contains($0) }
            guard !targetLocales.isEmpty else { continue }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            let parsed = files
                .compactMap { parsePreviewFile(url: $0) }
                .filter { $0.device.platform == platform }
                .sorted { $0.fileName < $1.fileName }
            parsedByFolder.append((targetLocales, parsed, ScreenshotFolderMap.fanOut[folder.lastPathComponent] != nil))
        }
        parsedByFolder = parsedByFolder.filter { !$0.isFanOut } + parsedByFolder.filter(\.isFanOut)

        // Read resolution + duration once per file, concurrently. Fan-out folders share their files.
        let urls = Set(parsedByFolder.flatMap { $0.files.map(\.fileURL) })
        let metadata = await loadMetadata(for: urls)

        var result: [String: [LocalPreview]] = [:]
        var skipped: [String] = []
        for (locales, files, _) in parsedByFolder {
            for locale in locales {
                var taken = Set((result[locale] ?? []).map(\.id))
                for original in files {
                    let id = "\(locale)|\(original.device.rawValue)|\(original.slot)"
                    guard taken.insert(id).inserted else {
                        let folder = original.fileURL.deletingLastPathComponent().lastPathComponent
                        skipped.append("\(folder)/\(original.fileName) for \(locale)")
                        continue
                    }
                    var file = LocalPreview(
                        id: id,
                        locale: locale,
                        device: original.device,
                        slot: original.slot,
                        fileURL: original.fileURL,
                        fileName: original.fileName,
                        fileSize: original.fileSize
                    )
                    if let meta = metadata[original.fileURL] {
                        file.width = meta.width
                        file.height = meta.height
                        file.durationSeconds = meta.duration
                    }
                    result[locale, default: []].append(file)
                }
            }
        }

        for key in result.keys {
            result[key]?.sort { lhs, rhs in
                if lhs.device != rhs.device { return lhs.device.rawValue < rhs.device.rawValue }
                return lhs.slot < rhs.slot
            }
        }
        return (result, skipped)
    }

    private static func parsePreviewFile(url: URL) -> LocalPreview? {
        let ext = url.pathExtension.lowercased()
        guard videoExtensions.contains(ext) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        guard name == "video" || name.hasPrefix("video_") else { return nil }

        var rest = String(name.dropFirst("video".count))
        var device = PreviewDisplayType.iphone67
        for candidate in PreviewDisplayType.allCases {
            guard let suffix = candidate.fileSuffix, rest.hasSuffix(suffix) else { continue }
            device = candidate
            rest = String(rest.dropLast(suffix.count))
            break
        }

        // Remaining is "" (slot 1) or "_<N>".
        let slot: Int
        if rest.isEmpty {
            slot = 1
        } else if rest.hasPrefix("_"), let n = Int(rest.dropFirst()) {
            slot = n
        } else {
            return nil
        }
        guard (1...PreviewDisplayType.maxPerSet).contains(slot) else { return nil }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return LocalPreview(
            id: "\(device.rawValue)|\(slot)",  // placeholder, re-keyed per-locale by caller
            locale: "",
            device: device,
            slot: slot,
            fileURL: url,
            fileName: url.lastPathComponent,
            fileSize: size
        )
    }

    private struct VideoMetadata: Sendable {
        let width: Int
        let height: Int
        let duration: Double
    }

    private static func loadMetadata(for urls: Set<URL>) async -> [URL: VideoMetadata] {
        await withTaskGroup(of: (URL, VideoMetadata?).self) { group in
            for url in urls {
                group.addTask { (url, await readMetadata(url: url)) }
            }
            var out: [URL: VideoMetadata] = [:]
            for await (url, meta) in group {
                if let meta { out[url] = meta }
            }
            return out
        }
    }

    nonisolated private static func readMetadata(url: URL) async -> VideoMetadata? {
        let asset = AVURLAsset(url: url)
        do {
            let duration = try await asset.load(.duration)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else { return nil }
            let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
            // Apply the rotation so a portrait video recorded as rotated landscape reports portrait size.
            let oriented = naturalSize.applying(transform)
            return VideoMetadata(
                width: Int(abs(oriented.width).rounded()),
                height: Int(abs(oriented.height).rounded()),
                duration: duration.seconds
            )
        } catch {
            return nil
        }
    }
}

// MARK: - ASC Delivery State

extension AppPreviewResource {
    private var assetState: String { (attributes.assetDeliveryState?.state ?? "").uppercased() }
    private var videoState: String? { attributes.videoDeliveryState?.state?.uppercased() }

    /// Bytes ingested *and* (when ASC reports it) the video transcoded — what "Add for Review" requires.
    var isComplete: Bool {
        assetState == "COMPLETE" && (videoState == nil || videoState == "COMPLETE")
    }

    var isProblem: Bool {
        if assetState == "FAILED" || videoState == "FAILED" { return true }
        if let errs = attributes.assetDeliveryState?.errors, !errs.isEmpty { return true }
        if let errs = attributes.videoDeliveryState?.errors, !errs.isEmpty { return true }
        return false
    }

    var isPendingDelivery: Bool { !isComplete && !isProblem }

    var deliveryStateLabel: String {
        if assetState == "COMPLETE", let videoState, videoState != "COMPLETE" {
            return "VIDEO \(videoState)"
        }
        return assetState.isEmpty ? "UNKNOWN" : assetState
    }

    var problemSummary: String? {
        guard isProblem else { return nil }
        let err = attributes.videoDeliveryState?.errors?.first ?? attributes.assetDeliveryState?.errors?.first
        if let err { return err.description ?? err.code ?? "Delivery failed" }
        return deliveryStateLabel
    }
}
