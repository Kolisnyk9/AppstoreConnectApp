import Foundation
import CryptoKit
import ImageIO

// MARK: - Display Types

enum ScreenshotDisplayType: String, Sendable, CaseIterable {
    case iphone67 = "APP_IPHONE_67"              // ASC "6.9" slot — API value stays _67. Accepts 1290×2796 (6.7") and 1320×2868 (6.9")
    case iphone61 = "APP_IPHONE_61"              // ASC "6.1"/6.3"" slot — accepts 1179×2556 and 1206×2622
    case iphoneDuo = "APP_IPHONE_DUO"            // ASC "iPhone Duo" (foldable) slot — inner 2007×2853, outer 1398×2034 (and landscape)
    case ipadPro129 = "APP_IPAD_PRO_3GEN_129"    // iPad 12.9"/13" combined slot — accepts 2064×2752, 2048×2732 (and landscape)
    case mac = "APP_DESKTOP"                     // Mac slot — accepts 1280×800, 1440×900, 2560×1600, 2880×1800
    case ipadPro129Legacy = "APP_IPAD_PRO_129"   // legacy iPad Pro (2nd Gen) 12.9" slot — read-only (detect + delete). Never upload here.
    case iphone65Legacy = "APP_IPHONE_65"        // legacy iPhone 6.5" slot — read-only (detect + delete). We now upload 6.9" to _67 instead.

    /// Which platform's app record this slot belongs to. ASC rejects a set whose display type doesn't
    /// match the version's platform, so this is what keeps Mac files out of an iOS upload and back.
    var platform: AppPlatform { self == .mac ? .macOS : .ios }

    /// Slots that exist at all for `platform` — including legacy ones, which still need detecting.
    static func all(for platform: AppPlatform) -> [ScreenshotDisplayType] {
        allCases.filter { $0.platform == platform }
    }

    /// Display types we actively upload to. Legacy slots are intentionally excluded from uploads — files
    /// uploaded to them with the wrong dimensions trigger ASC's "dimensions wrong" error.
    static func uploadTargets(for platform: AppPlatform) -> [ScreenshotDisplayType] {
        all(for: platform).filter { !$0.isLegacy }
    }

    /// Cleanup-only slots: never uploaded to, but detected and offered for deletion because leftover
    /// screenshots there block ASC review with a "dimensions wrong" error.
    var isLegacy: Bool { self == .ipadPro129Legacy || self == .iphone65Legacy }

    var isIPhone: Bool { self == .iphone67 || self == .iphone61 || self == .iphoneDuo || self == .iphone65Legacy }

    /// iPhone slots we can upload to, largest first. Unsuffixed `screen_N.png` files are routed to the one
    /// whose accepted sizes match the image's pixel dimensions.
    static let iPhoneUploadTargets: [ScreenshotDisplayType] = [.iphone67, .iphone61, .iphoneDuo]

    /// Pick the iPhone slot for an image of this size. Falls back to 6.9" (then fails the size check
    /// with a message listing every supported size).
    static func detectIPhone(width: Int, height: Int) -> ScreenshotDisplayType {
        iPhoneUploadTargets.first { $0.accepts(width: width, height: height) } ?? .iphone67
    }

    /// Pick any uploadable slot whose accepted sizes match, iPhone first. Nil when nothing matches.
    static func detect(width: Int, height: Int) -> ScreenshotDisplayType? {
        let order = iPhoneUploadTargets + allCases.filter { !$0.isLegacy && !iPhoneUploadTargets.contains($0) }
        return order.first { $0.accepts(width: width, height: height) }
    }

    /// Portrait pixel sizes ASC accepts for this slot (landscape = swapped). Anything else is uploaded fine
    /// but then FAILED by Apple's asset pipeline minutes later — so we check before uploading.
    var acceptedPortraitSizes: [(width: Int, height: Int)] {
        switch self {
        case .iphone67: return [(1320, 2868), (1290, 2796), (1260, 2736)]
        case .iphone61: return [(1206, 2622), (1179, 2556)]
        case .iphoneDuo: return [(2007, 2853), (1398, 2034)]
        case .ipadPro129: return [(2064, 2752), (2048, 2732)]
        case .mac: return [(800, 1280), (900, 1440), (1600, 2560), (1800, 2880)]
        case .ipadPro129Legacy: return [(2048, 2732)]
        case .iphone65Legacy: return [(1242, 2688), (1284, 2778)]
        }
    }

    func accepts(width: Int, height: Int) -> Bool {
        acceptedPortraitSizes.contains { ($0.width == width && $0.height == height) || ($0.width == height && $0.height == width) }
    }

    var acceptedSizesLabel: String {
        acceptedPortraitSizes.map { "\($0.width)×\($0.height)" }.joined(separator: ", ")
    }

    var label: String {
        switch self {
        case .iphone67: return "iPhone 6.9\""
        case .iphone61: return "iPhone 6.1\"/6.3\""
        case .iphoneDuo: return "iPhone Duo"
        case .ipadPro129: return "iPad 13\""
        case .mac: return "Mac"
        case .ipadPro129Legacy: return "iPad 12.9\" (legacy)"
        case .iphone65Legacy: return "iPhone 6.5\" (legacy)"
        }
    }

    var iconName: String {
        switch self {
        case .iphone67, .iphone61, .iphoneDuo, .iphone65Legacy: return "iphone"
        case .ipadPro129, .ipadPro129Legacy: return "ipad"
        case .mac: return "macwindow"
        }
    }

    /// Filename suffix that selects this slot, e.g. `screen_1_ipad.png`. The iPhone slot is the
    /// unsuffixed default, so it has none.
    var fileSuffix: String? {
        switch self {
        case .ipadPro129: return "_ipad"
        case .mac: return "_mac"
        case .iphoneDuo: return "_duo"
        case .iphone67, .iphone61, .ipadPro129Legacy, .iphone65Legacy: return nil
        }
    }
}

// MARK: - Device Folders

/// A top-level folder that groups screenshots by device rather than by language, as in
/// `root/iPhone/en-US/screen_1.png`, `root/iPad/en-US/…`, `root/iPhone-Duo/en-US/…`.
enum ScreenshotDeviceFolder: Sendable {
    /// Every file inside goes to this slot (unless its name carries another slot's suffix).
    case fixed(ScreenshotDisplayType)
    /// iPhone 6.9" or 6.1"/6.3", chosen per file by pixel size.
    case iPhone

    /// Matches folder names case-insensitively, ignoring spaces, dashes and underscores:
    /// `iPhone`, `iPad`, `iPhone-Duo` / `iPhone Duo` / `Duo`, `Mac` / `macOS`.
    init?(folderName: String) {
        let key = folderName.lowercased().filter { $0.isLetter || $0.isNumber }
        switch key {
        case "iphone": self = .iPhone
        case "iphoneduo", "duo": self = .fixed(.iphoneDuo)
        case "ipad": self = .fixed(.ipadPro129)
        case "mac", "macos": self = .fixed(.mac)
        default: return nil
        }
    }
}

// MARK: - Local Screenshot File

struct LocalScreenshot: Sendable, Identifiable {
    let id: String  // "<locale>|<device>|<slot>"
    let locale: String
    let device: ScreenshotDisplayType
    let slot: Int
    let fileURL: URL
    let fileName: String
    let fileSize: Int
}

// MARK: - Folder → Locale Mapping

/// Maps a folder name on disk to one or more ASC locale codes.
/// Multi-value entries fan out (e.g. `en` → en-AU, en-CA, en-GB, en-US — English translations are identical).
/// Unlisted folder names are assumed to match an ASC locale code verbatim.
enum ScreenshotFolderMap {
    static let fanOut: [String: [String]] = [
        "en": ["en-AU", "en-CA", "en-GB", "en-US"],
    ]

    static func locales(for folderName: String) -> [String] {
        if let mapped = fanOut[folderName] { return mapped }
        return [folderName]
    }
}

// MARK: - Scanner

enum ScreenshotScannerError: Error, LocalizedError {
    case notADirectory(URL)
    case readFailed(URL, Error)

    var errorDescription: String? {
        switch self {
        case .notADirectory(let url): return "Not a directory: \(url.path)"
        case .readFailed(let url, let err): return "Could not read \(url.lastPathComponent): \(err.localizedDescription)"
        }
    }
}

enum ScreenshotScanner {
    /// Scan a root folder containing per-locale subfolders (`en`, `de-DE`, `tr`, …), or device folders
    /// (`iPhone/`, `iPad/`, `iPhone-Duo/`, `Mac/`) that each contain per-locale subfolders. Both can sit
    /// side by side.
    /// Inside each subfolder, parse `screen_<N>.png` (iPhone), `screen_<N>_duo.png` (iPhone Duo),
    /// `screen_<N>_ipad.png` (iPad) and `screen_<N>_mac.png` (Mac). Number-first names exported from
    /// design tools (`01-offline-reader.png`) work too; the leading number is the position.
    ///
    /// Files are then narrowed to `platform`, so one root folder can serve both an iOS and a macOS app
    /// record: the Mac app picks up only `_mac` files and ignores the iPhone/iPad ones sitting beside
    /// them, and vice versa. Uploading a file to a slot from the wrong platform is what ASC rejects.
    ///
    /// Returns screenshots keyed by ASC locale code (fan-out applied for multi-locale folders like `en`).
    static func scan(rootFolder: URL, knownASCLocales: Set<String>, platform: AppPlatform) throws -> [String: [LocalScreenshot]] {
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

        var result: [String: [LocalScreenshot]] = [:]
        var localeFolders: [URL] = []

        for folder in subfolders {
            if let deviceFolder = ScreenshotDeviceFolder(folderName: folder.lastPathComponent) {
                let inner = (try? FileManager.default
                    .contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
                    .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }) ?? []
                collect(localeFolders: inner, deviceFolder: deviceFolder, knownASCLocales: knownASCLocales, platform: platform, into: &result)
            } else {
                localeFolders.append(folder)
            }
        }
        collect(localeFolders: localeFolders, deviceFolder: nil, knownASCLocales: knownASCLocales, platform: platform, into: &result)

        // Sort each locale's screenshots by device then slot
        for key in result.keys {
            result[key]?.sort { lhs, rhs in
                if lhs.device != rhs.device { return lhs.device.rawValue < rhs.device.rawValue }
                return lhs.slot < rhs.slot
            }
        }
        return result
    }

    /// Parse each `<locale>/` folder's files into `result`, keyed by ASC locale. A file whose locale,
    /// device and slot already came from another folder is skipped, so the first one found wins.
    private static func collect(
        localeFolders: [URL],
        deviceFolder: ScreenshotDeviceFolder?,
        knownASCLocales: Set<String>,
        platform: AppPlatform,
        into result: inout [String: [LocalScreenshot]]
    ) {
        for folder in localeFolders {
            let targetLocales = ScreenshotFolderMap.locales(for: folder.lastPathComponent)
                .filter { knownASCLocales.contains($0) }
            guard !targetLocales.isEmpty else { continue }

            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles])) ?? []
            let parsed = files
                .compactMap { parseScreenshotFile(url: $0, deviceFolder: deviceFolder) }
                .filter { $0.device.platform == platform }

            for locale in targetLocales {
                var taken = Set((result[locale] ?? []).map(\.id))
                for original in parsed {
                    let id = "\(locale)|\(original.device.rawValue)|\(original.slot)"
                    guard taken.insert(id).inserted else { continue }
                    result[locale, default: []].append(LocalScreenshot(
                        id: id,
                        locale: locale,
                        device: original.device,
                        slot: original.slot,
                        fileURL: original.fileURL,
                        fileName: original.fileName,
                        fileSize: original.fileSize
                    ))
                }
            }
        }
    }

    private static func parseScreenshotFile(url: URL, deviceFolder: ScreenshotDeviceFolder?) -> LocalScreenshot? {
        let name = url.deletingPathExtension().lastPathComponent.lowercased()
        let ext = url.pathExtension.lowercased()
        guard ext == "png" || ext == "jpg" || ext == "jpeg" else { return nil }

        // screen_<N>_ipad / <N>-name_ipad → iPad
        // screen_<N>_mac  / <N>-name_mac  → Mac
        // screen_<N>_duo  / <N>-name_duo  → iPhone Duo
        // screen_<N>      / <N>-name      → iPhone; 6.9", 6.1"/6.3" or Duo is picked by pixel size
        var stem = name
        var device = ScreenshotDisplayType.iphone67
        var hasDeviceSuffix = false
        for candidate in ScreenshotDisplayType.allCases {
            guard let suffix = candidate.fileSuffix, stem.hasSuffix(suffix) else { continue }
            device = candidate
            stem = String(stem.dropLast(suffix.count))
            hasDeviceSuffix = true
            break
        }

        let slotDigits: Substring
        if stem.hasPrefix("screen_") {
            slotDigits = stem.dropFirst("screen_".count)
        } else {
            // Number-first: "01-offline-reader", "2_home", "3". The number must stand alone.
            let digits = stem.prefix(while: \.isASCII).prefix(while: \.isNumber)
            let rest = stem.dropFirst(digits.count)
            guard !digits.isEmpty, rest.isEmpty || "-_ .".contains(rest.first!) else { return nil }
            slotDigits = digits
        }
        guard let slot = Int(slotDigits), slot > 0 else { return nil }

        // No suffix: a device folder decides; otherwise the pixel size does. A file that fits no
        // slot stays on iPhone 6.9" and fails the size check before upload, listing the right sizes.
        if !hasDeviceSuffix {
            let px = ScreenshotDimensions.pixelSize(of: url)
            switch deviceFolder {
            case .fixed(let forced):
                device = forced
            case .iPhone:
                if let px { device = ScreenshotDisplayType.detectIPhone(width: px.width, height: px.height) }
            case nil:
                if let px { device = ScreenshotDisplayType.detect(width: px.width, height: px.height) ?? .iphone67 }
            }
        }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return LocalScreenshot(
            id: "\(device.rawValue)|\(slot)",  // placeholder, re-keyed per-locale by caller
            locale: "",
            device: device,
            slot: slot,
            fileURL: url,
            fileName: url.lastPathComponent,
            fileSize: size
        )
    }
}

// MARK: - ASC Problem Detection

extension AppScreenshotResource {
    /// True only when Apple's asset pipeline has fully ingested and validated the file.
    /// This is the state "Add for Review" requires.
    var isComplete: Bool {
        (attributes.assetDeliveryState?.state ?? "").uppercased() == "COMPLETE"
    }

    /// An ASC screenshot is a "problem" if Apple's asset delivery pipeline flagged it (FAILED state or errors).
    var isProblem: Bool {
        let state = (attributes.assetDeliveryState?.state ?? "").uppercased()
        if state == "FAILED" { return true }
        if let errs = attributes.assetDeliveryState?.errors, !errs.isEmpty { return true }
        return false
    }

    /// Not yet usable for review, but also not a hard failure — Apple's pipeline is still working on it.
    /// (states like `UPLOADING`, `AWAITING_UPLOAD`, `UPLOAD_COMPLETE`). These are what ASC calls "still in progress".
    var isPendingDelivery: Bool { !isComplete && !isProblem }

    var deliveryStateLabel: String {
        (attributes.assetDeliveryState?.state ?? "UNKNOWN").uppercased()
    }

    var problemSummary: String? {
        guard isProblem else { return nil }
        if let err = attributes.assetDeliveryState?.errors?.first {
            return err.description ?? err.code ?? "Delivery failed"
        }
        return attributes.assetDeliveryState?.state ?? "Delivery failed"
    }
}

// MARK: - MD5 Checksum

enum ChecksumHelper {
    static func md5Hex(of data: Data) -> String {
        let digest = Insecure.MD5.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Dimension Check

enum ScreenshotDimensionError: LocalizedError {
    case wrongSize(device: ScreenshotDisplayType, files: [(name: String, width: Int, height: Int)])

    var errorDescription: String? {
        switch self {
        case .wrongSize(let device, let files):
            let first = files[0]
            let needs = device.isIPhone
                ? ScreenshotDisplayType.iPhoneUploadTargets.map { "\($0.label): \($0.acceptedSizesLabel)" }.joined(separator: "; ")
                : device.acceptedSizesLabel
            return "\(files.count) file\(files.count == 1 ? "" : "s") wrong size for \(device.isIPhone ? "iPhone" : device.label) " +
                "(e.g. \(first.name) is \(first.width)×\(first.height); supported: \(needs))."
        }
    }
}

enum ScreenshotDimensions {
    static func pixelSize(of url: URL) -> (width: Int, height: Int)? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (w, h)
    }

    /// Throws if any file doesn't match its slot's accepted sizes. Unreadable files are left to ASC.
    static func validate(_ files: [LocalScreenshot]) throws {
        for (device, group) in Dictionary(grouping: files, by: \.device) {
            let bad = group.compactMap { f -> (String, Int, Int)? in
                guard let size = pixelSize(of: f.fileURL), !device.accepts(width: size.width, height: size.height) else { return nil }
                return (f.fileName, size.width, size.height)
            }
            if !bad.isEmpty {
                throw ScreenshotDimensionError.wrongSize(device: device, files: bad.map { (name: $0.0, width: $0.1, height: $0.2) })
            }
        }
    }
}
