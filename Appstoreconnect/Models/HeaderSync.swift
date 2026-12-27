import Foundation
import AVFoundation
import CoreGraphics
import CryptoKit
import ImageIO

// Creative assets (iOS 27+): the Product Page Header and the Search Results asset. Each is one video or
// image per localization, uploaded to the app's Asset Library as a CREATIVE_ASSETS item and attached to
// an App Store version localization through an `appAssetLibraryPlacements` record.
//
// Folder layout mirrors Screenshots / App Previews: one subfolder per locale (an `en` folder fans out
// to every English storefront). Both placements can share one folder:
//   header.mp4 / .mov / .m4v   → header video        search.mp4 …          → search results video
//   header_poster.png / .jpg   → header poster frame search_poster.png …   → search poster frame
//   header.png / .jpg          → header image        search.png / .jpg     → search results image
// An image is used only when the folder has no video for that placement.

nonisolated enum CreativePlacement: String, CaseIterable, Identifiable, Sendable {
    case header, searchResults
    var id: String { rawValue }

    var placementType: String {
        self == .header ? "PRODUCT_PAGE_HEADER_ASSET" : "APP_STORE_SEARCH_RESULTS_ASSET"
    }

    var title: String { self == .header ? "Header" : "Search Results" }

    /// File stem inside each locale folder: `header.mp4`, `search_poster.png`, …
    var fileStem: String { self == .header ? "header" : "search" }

    var icon: String { self == .header ? "rectangle.inset.topleft.filled" : "magnifyingglass" }

    var summary: String {
        switch self {
        case .header: return "Shown at the top of your product page. Starts muted; viewers can turn sound on."
        case .searchResults: return "Shown for your app in App Store search results, always muted. Without one, Apple uses your screenshots and previews."
        }
    }

    /// Human-readable size rules, also used in warnings and the guide.
    var sizeRule: String {
        switch self {
        case .header: return "3840×1646 (21:9); images may also be 5244×2950 (16:9, PNG)"
        case .searchResults: return "3:2 from 1920×1280 to 3840×2560; images may also be 5244×2950 (16:9, PNG)"
        }
    }

    func acceptsVideo(width w: Int, height h: Int) -> Bool {
        switch self {
        case .header: return (w, h) == HeaderSpec.videoSize
        case .searchResults: return Self.isThreeByTwo(w, h)
        }
    }

    func acceptsImage(width w: Int, height h: Int) -> Bool {
        if (w, h) == (5244, 2950) { return true }
        switch self {
        case .header: return (w, h) == (3840, 1646)
        case .searchResults: return Self.isThreeByTwo(w, h)
        }
    }

    private static func isThreeByTwo(_ w: Int, _ h: Int) -> Bool {
        (1920...3840).contains(w) && (1280...2560).contains(h) && w * 2 == h * 3
    }
}

nonisolated enum HeaderMediaKind: String, Sendable {
    case video, image
}

/// Apple's published header specs. The live reference data (Asset Library › ruler) is authoritative;
/// these drive local warnings only, and ASC makes the final call.
nonisolated enum HeaderSpec {
    static let videoSize = (width: 3840, height: 1646)
    static let durationRange: ClosedRange<Double> = 5...30
    static let frameRates: [Double] = [30, 60]
    static let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg"]
}

nonisolated struct LocalHeader: Sendable, Identifiable {
    var id: String { locale }
    let locale: String
    let folderName: String
    let placement: CreativePlacement
    let kind: HeaderMediaKind
    let fileURL: URL
    let fileSize: Int
    let posterURL: URL?
    var width: Int?
    var height: Int?
    var durationSeconds: Double?
    var frameRate: Double?
    /// SHA-256 of the file — identical files across locales are uploaded once and placed many times.
    var contentHash: String?
    /// Frame matching `posterURL`, formatted HH:MM:SS:FF for `previewFrameTimeCode`.
    var posterTimeCode: String?

    var fileName: String { fileURL.lastPathComponent }

    var mimeType: String {
        switch fileURL.pathExtension.lowercased() {
        case "mov": return "video/quicktime"
        case "m4v": return "video/x-m4v"
        case "mp4": return "video/mp4"
        case "png": return "image/png"
        default: return "image/jpeg"
        }
    }

    var validationWarnings: [String] {
        var out: [String] = []
        if let w = width, let h = height {
            let ok = kind == .video ? placement.acceptsVideo(width: w, height: h) : placement.acceptsImage(width: w, height: h)
            if !ok { out.append("\(w)×\(h) — \(placement.title.lowercased()) needs \(placement.sizeRule)") }
        }
        if kind == .video {
            if let d = durationSeconds, !HeaderSpec.durationRange.contains(d.rounded(.toNearestOrEven)) {
                out.append(String(format: "%.1fs — must be 5–30 seconds", d))
            }
            if let fps = frameRate, !HeaderSpec.frameRates.contains(where: { abs($0 - fps) < 0.5 }) {
                out.append(String(format: "%.2f fps — must be 30 or 60", fps))
            }
        }
        return out
    }

    var summary: String {
        var parts: [String] = []
        if let w = width, let h = height { parts.append("\(w)×\(h)") }
        if let d = durationSeconds { parts.append(String(format: "%.0fs", d)) }
        if let fps = frameRate { parts.append(String(format: "%.0f fps", fps)) }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(fileSize), countStyle: .file))
        return parts.joined(separator: " · ")
    }
}

// MARK: - Scanner

enum HeaderScanner {
    /// Scan `rootFolder/<locale>/header.*`. Files directly in the root (masters, previews) are ignored.
    /// Returns headers keyed by ASC locale, plus folder names that matched no locale on the version.
    static func scan(rootFolder: URL, placement: CreativePlacement, knownASCLocales: Set<String>) throws -> (headers: [String: LocalHeader], unmatched: [String]) {
        let fm = FileManager.default
        let subfolders = try fm
            .contentsOfDirectory(at: rootFolder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }

        var headers: [String: LocalHeader] = [:]
        var unmatched: [String] = []

        for folder in subfolders.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            guard let picked = pick(from: files, stem: placement.fileStem) else { continue }

            let targets = ScreenshotFolderMap.locales(for: folder.lastPathComponent).filter { knownASCLocales.contains($0) }
            if targets.isEmpty {
                unmatched.append(folder.lastPathComponent)
                continue
            }
            let size = (try? picked.media.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            for locale in targets {
                headers[locale] = LocalHeader(
                    locale: locale,
                    folderName: folder.lastPathComponent,
                    placement: placement,
                    kind: picked.kind,
                    fileURL: picked.media,
                    fileSize: size,
                    posterURL: picked.poster
                )
            }
        }
        return (headers, unmatched)
    }

    /// A video named `<stem>.*` wins; otherwise an image `<stem>.*`. `<stem>_poster.*` is the poster.
    private static func pick(from files: [URL], stem name: String) -> (kind: HeaderMediaKind, media: URL, poster: URL?)? {
        func stem(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent.lowercased() }
        func ext(_ url: URL) -> String { url.pathExtension.lowercased() }

        let poster = files.first { stem($0) == "\(name)_poster" && HeaderSpec.imageExtensions.contains(ext($0)) }
        if let video = files.first(where: { stem($0) == name && HeaderSpec.videoExtensions.contains(ext($0)) }) {
            return (.video, video, poster)
        }
        if let image = files.first(where: { stem($0) == name && HeaderSpec.imageExtensions.contains(ext($0)) }) {
            return (.image, image, nil)
        }
        return nil
    }

    // MARK: Metadata

    /// Fills dimensions, duration, frame rate, content hash and (for videos with a poster) the
    /// matching frame's timecode. `@concurrent` keeps the hashing and frame decoding off the main
    /// actor (this target defaults to MainActor isolation, so it would otherwise freeze the UI).
    @concurrent nonisolated static func inspect(_ header: LocalHeader) async -> LocalHeader {
        var out = header
        out.contentHash = sha256(of: header.fileURL)
        switch header.kind {
        case .image:
            if let size = imagePixelSize(header.fileURL) {
                out.width = size.width
                out.height = size.height
            }
        case .video:
            let asset = AVURLAsset(url: header.fileURL)
            if let track = try? await asset.loadTracks(withMediaType: .video).first,
               let (natural, transform, fps) = try? await track.load(.naturalSize, .preferredTransform, .nominalFrameRate) {
                let size = natural.applying(transform)
                out.width = Int(abs(size.width).rounded())
                out.height = Int(abs(size.height).rounded())
                out.frameRate = Double(fps)
            }
            if let duration = try? await asset.load(.duration) {
                out.durationSeconds = duration.seconds
            }
            if let poster = header.posterURL, let fps = out.frameRate, fps > 0 {
                out.posterTimeCode = await PosterFrameFinder.timeCode(video: asset, poster: poster, fps: fps)
            }
        }
        return out
    }

    nonisolated private static func sha256(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try? handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    nonisolated static func imagePixelSize(_ url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }
}

// MARK: - Poster frame

/// Finds the video frame that best matches a poster image, so a designer's exported poster maps onto
/// the `previewFrameTimeCode` Apple expects. Decodes the video once, sequentially, scaled down to a
/// small thumbnail (seeking frame-by-frame in 4K H.264 is ~100× slower), and compares color pixels.
nonisolated enum PosterFrameFinder {
    private static let sampleSize = (width: 192, height: 82)

    static func timeCode(video asset: AVURLAsset, poster: URL, fps: Double) async -> String? {
        guard let posterImage = loadCGImage(poster),
              let target = grayscale(posterImage),
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let reader = try? AVAssetReader(asset: asset) else { return nil }

        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: sampleSize.width,
            kCVPixelBufferHeightKey as String: sampleSize.height,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var best: (seconds: Double, error: Double)?
        while let sample = output.copyNextSampleBuffer() {
            guard let buffer = CMSampleBufferGetImageBuffer(sample), let pixels = grayscale(buffer) else { continue }
            let error = meanSquaredError(pixels, target)
            if best == nil || error < best!.error {
                best = (CMSampleBufferGetPresentationTimeStamp(sample).seconds, error)
            }
        }
        guard let best else { return nil }
        return format(frame: Int((best.seconds * fps).rounded()), fps: Int(fps.rounded()))
    }

    private static func meanSquaredError(_ a: [UInt8], _ b: [UInt8]) -> Double {
        var sum = 0.0
        for i in 0..<min(a.count, b.count) {
            let d = Double(a[i]) - Double(b[i])
            sum += d * d
        }
        return sum / Double(max(a.count, 1))
    }

    /// BGR bytes of a BGRA pixel buffer already scaled to `sampleSize` by the reader.
    private static func grayscale(_ buffer: CVPixelBuffer) -> [UInt8]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard w == sampleSize.width, h == sampleSize.height else { return nil }
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var out = [UInt8](repeating: 0, count: w * h * 3)
        for y in 0..<h {
            for x in 0..<w {
                let p = bytes + y * rowBytes + x * 4
                let o = (y * w + x) * 3
                out[o] = p[0]; out[o + 1] = p[1]; out[o + 2] = p[2]
            }
        }
        return out
    }

    /// HH:MM:SS:FF
    static func format(frame: Int, fps: Int) -> String {
        let totalSeconds = frame / max(fps, 1)
        return String(format: "%02d:%02d:%02d:%02d", totalSeconds / 3600, (totalSeconds / 60) % 60, totalSeconds % 60, frame % max(fps, 1))
    }

    private static func loadCGImage(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 384,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Poster → BGRA at `sampleSize`, reduced to BGR bytes exactly like the video frames.
    private static func grayscale(_ image: CGImage) -> [UInt8]? {
        let (w, h) = sampleSize
        var bgra = [UInt8](repeating: 0, count: w * h * 4)
        let ok = bgra.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            ) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var out = [UInt8](repeating: 0, count: w * h * 3)
        for i in 0..<(w * h) {
            out[i * 3] = bgra[i * 4]; out[i * 3 + 1] = bgra[i * 4 + 1]; out[i * 3 + 2] = bgra[i * 4 + 2]
        }
        return out
    }
}

// MARK: - Request bodies

nonisolated struct ResourceIdentifier: Encodable, Sendable {
    let type: String
    let id: String
}

nonisolated struct ToOneRelationship: Encodable, Sendable {
    let data: ResourceIdentifier
}

nonisolated struct AssetLibraryMediaCreateRequest: Encodable, Sendable {
    struct Body: Encodable, Sendable {
        struct Attributes: Encodable, Sendable {
            let category: String
            let fileName: String
            let fileSize: Int
            let previewFrameTimeCode: String?
        }
        struct Relationships: Encodable, Sendable {
            let assetLibrary: ToOneRelationship
        }
        let type: String
        let attributes: Attributes
        let relationships: Relationships
    }
    let data: Body

    init(kind: HeaderMediaKind, libraryID: String, fileName: String, fileSize: Int, previewFrameTimeCode: String?) {
        data = Body(
            type: kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages",
            attributes: .init(
                category: "CREATIVE_ASSETS",
                fileName: fileName,
                fileSize: fileSize,
                previewFrameTimeCode: kind == .video ? previewFrameTimeCode : nil
            ),
            relationships: .init(assetLibrary: .init(data: .init(type: "appAssetLibraries", id: libraryID)))
        )
    }
}

/// Commit after the chunks are uploaded. Unlike screenshots, Asset Library media takes no checksum.
nonisolated struct AssetLibraryMediaCommitRequest: Encodable, Sendable {
    struct Body: Encodable, Sendable {
        struct Attributes: Encodable, Sendable { let uploaded: Bool }
        let type: String
        let id: String
        let attributes: Attributes
    }
    let data: Body

    init(kind: HeaderMediaKind, id: String) {
        data = Body(type: kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages", id: id, attributes: .init(uploaded: true))
    }
}

nonisolated struct AssetLibraryPlacementCreateRequest: Encodable, Sendable {
    struct Body: Encodable, Sendable {
        struct Attributes: Encodable, Sendable { let placementType: String }
        struct Relationships: Encodable, Sendable {
            let appStoreVersionLocalization: ToOneRelationship
            let video: ToOneRelationship?
            let image: ToOneRelationship?
        }
        let type = "appAssetLibraryPlacements"
        let attributes: Attributes
        let relationships: Relationships
    }
    let data: Body

    init(placementType: String, versionLocalizationID: String, kind: HeaderMediaKind, mediaID: String) {
        let media = ToOneRelationship(data: .init(type: kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages", id: mediaID))
        data = Body(
            attributes: .init(placementType: placementType),
            relationships: .init(
                appStoreVersionLocalization: .init(data: .init(type: "appStoreVersionLocalizations", id: versionLocalizationID)),
                video: kind == .video ? media : nil,
                image: kind == .image ? media : nil
            )
        )
    }
}

/// Response to a media reservation: the id plus where to PUT the bytes.
nonisolated struct AssetLibraryMediaReservation: Decodable, Sendable {
    nonisolated struct Resource: Decodable, Sendable {
        nonisolated struct Attributes: Decodable, Sendable {
            let state: String?
            let uploadOperations: [AppScreenshotResource.UploadOperation]?
        }
        let id: String
        let attributes: Attributes?
    }
    let data: Resource
}
