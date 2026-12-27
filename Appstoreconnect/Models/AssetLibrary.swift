import Foundation

// The Asset Library endpoints are live but absent from Apple's published OpenAPI spec, so their
// attribute shapes aren't contractual. Everything here decodes into a loose JSON tree and pulls
// known fields out by trying several plausible keys, so a renamed attribute degrades to a blank
// cell instead of a decoding failure that hides the whole library.

// MARK: - Loose JSON

nonisolated enum JSONValue: Decodable, Sendable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let v = try? container.decode(Bool.self) { self = .bool(v) }
        else if let v = try? container.decode(Double.self) { self = .number(v) }
        else if let v = try? container.decode(String.self) { self = .string(v) }
        else if let v = try? container.decode([String: JSONValue].self) { self = .object(v) }
        else if let v = try? container.decode([JSONValue].self) { self = .array(v) }
        else { self = .null }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let dict) = self { return dict[key] }
        return nil
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n.rounded() == n ? String(Int(n)) : String(n)
        case .bool(let b): return b ? "true" : "false"
        default: return nil
        }
    }

    var int: Int? {
        switch self {
        case .number(let n): return Int(n)
        case .string(let s): return Int(s)
        default: return nil
        }
    }

    var array: [JSONValue]? {
        if case .array(let a) = self { return a }
        return nil
    }

    /// Compact single-line rendering for the raw-attributes inspector.
    var displayText: String {
        switch self {
        case .string(let s): return s
        case .number, .bool: return string ?? ""
        case .null: return "—"
        case .array(let items): return "[" + items.map(\.displayText).joined(separator: ", ") + "]"
        case .object(let dict):
            return "{" + dict.keys.sorted().map { "\($0): \(dict[$0]!.displayText)" }.joined(separator: ", ") + "}"
        }
    }
}

/// A JSON:API resource with untyped attributes.
nonisolated struct LooseResource: Decodable, Sendable, Identifiable, Hashable {
    let id: String
    let type: String
    let attributes: [String: JSONValue]?
    let relationships: [String: JSONValue]?

    /// Id of a to-one relationship, e.g. `relationshipID("video")`.
    func relationshipID(_ name: String) -> String? {
        relationships?[name]?["data"]?["id"]?.string
    }

    func attr(_ keys: String...) -> JSONValue? {
        for key in keys { if let v = attributes?[key], v != .null { return v } }
        return nil
    }
}

/// Single-resource or collection envelope, plus the pagination link.
nonisolated struct LooseEnvelope: Decodable, Sendable {
    let data: [LooseResource]
    let included: [LooseResource]
    let next: String?

    private enum CodingKeys: String, CodingKey { case data, included, links }
    private struct Links: Decodable { let next: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let many = try? c.decode([LooseResource].self, forKey: .data) {
            data = many
        } else if try c.decodeNil(forKey: .data) {
            data = []   // an empty to-one relationship, e.g. a version without a build
        } else {
            data = [try c.decode(LooseResource.self, forKey: .data)]
        }
        included = (try? c.decode([LooseResource].self, forKey: .included)) ?? []
        next = (try? c.decode(Links.self, forKey: .links))?.next
    }
}

// MARK: - Domain

enum AssetMediaKind: String, CaseIterable, Identifiable, Sendable {
    case image, video
    var id: String { rawValue }
    var label: String { self == .image ? "Images" : "Videos" }
    var icon: String { self == .image ? "photo" : "video" }
}

/// What an asset is for — the way App Store Connect groups its library.
enum AssetUsage: String, CaseIterable, Identifiable, Sendable {
    case header, searchResults, screenshot, appPreview, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .header: return "Header"
        case .searchResults: return "Search Results"
        case .screenshot: return "Screenshots"
        case .appPreview: return "App Previews"
        case .other: return "Other"
        }
    }

    var icon: String {
        switch self {
        case .header: return "rectangle.inset.topleft.filled"
        case .searchResults: return "magnifyingglass"
        case .screenshot: return "photo.stack"
        case .appPreview: return "film.stack"
        case .other: return "questionmark.square.dashed"
        }
    }

    /// Usages split further by device size in the filter.
    var hasDeviceSizes: Bool { self == .screenshot || self == .appPreview }
}

/// Device size an App Store screenshot or preview targets, read off its pixel dimensions
/// (orientation-independent). Labels follow App Store Connect's naming.
enum AssetDeviceClass: String, CaseIterable, Identifiable, Sendable {
    case iPhone69, iPhone65, iPhone63, iPhone61, iPhone55, iPhone47, iPhone40, iPhone35
    case iPad13, iPad11, iPad105, iPad97
    case mac, tvVision, watch, unknown
    var id: String { rawValue }

    var label: String {
        switch self {
        case .iPhone69: return "iPhone 6.9″"
        case .iPhone65: return "iPhone 6.5″"
        case .iPhone63: return "iPhone 6.3″"
        case .iPhone61: return "iPhone 6.1″"
        case .iPhone55: return "iPhone 5.5″"
        case .iPhone47: return "iPhone 4.7″"
        case .iPhone40: return "iPhone 4″"
        case .iPhone35: return "iPhone 3.5″"
        case .iPad13: return "iPad 13″"
        case .iPad11: return "iPad 11″"
        case .iPad105: return "iPad 10.5″"
        case .iPad97: return "iPad 9.7″"
        case .mac: return "Mac"
        case .tvVision: return "Apple TV / Vision Pro"
        case .watch: return "Apple Watch"
        case .unknown: return "Other size"
        }
    }

    var family: String {
        switch self {
        case .iPhone69, .iPhone65, .iPhone63, .iPhone61, .iPhone55, .iPhone47, .iPhone40, .iPhone35: return "iPhone"
        case .iPad13, .iPad11, .iPad105, .iPad97: return "iPad"
        default: return "Other"
        }
    }

    var icon: String {
        switch family {
        case "iPhone": return "iphone"
        case "iPad": return "ipad"
        default: return self == .mac ? "macwindow" : self == .watch ? "applewatch" : "display"
        }
    }

    /// Short side × long side → device class. Covers screenshot and app preview sizes.
    static func from(width: Int, height: Int) -> AssetDeviceClass {
        let short = min(width, height), long = max(width, height)
        switch (short, long) {
        case (1320, 2868), (1290, 2796), (886, 1920): return .iPhone69
        case (1242, 2688), (1284, 2778): return .iPhone65
        case (1206, 2622), (1179, 2556): return .iPhone63
        case (1170, 2532), (1125, 2436), (1080, 2340): return .iPhone61
        case (1242, 2208), (1080, 1920): return .iPhone55
        case (750, 1334): return .iPhone47
        case (640, 1136): return .iPhone40
        case (640, 960): return .iPhone35
        case (2064, 2752), (2048, 2732), (1200, 1600): return .iPad13
        case (1668, 2420), (1668, 2388), (1640, 2360), (1488, 2266), (900, 1200): return .iPad11
        case (1668, 2224): return .iPad105
        case (1536, 2048), (768, 1024): return .iPad97
        case (800, 1280), (900, 1440), (1600, 2560), (1800, 2880): return .mac
        case (2160, 3840): return .tvVision   // 1080×1920 is read as iPhone 5.5″ above
        case (410, 502), (422, 514), (396, 484), (368, 448), (312, 390): return .watch
        default: return .unknown
        }
    }
}

/// Review lifecycle bucket shown as the status column. Raw states are kept for the inspector.
enum AssetStatus: String, CaseIterable, Identifiable, Sendable {
    case approved, inReview, notSubmitted, processing, rejected, archived, other
    var id: String { rawValue }

    var label: String {
        switch self {
        case .approved: return "Approved"
        case .inReview: return "In Review"
        case .notSubmitted: return "Not Submitted"
        case .processing: return "Processing"
        case .rejected: return "Rejected"
        case .archived: return "Archived"
        case .other: return "Other"
        }
    }

    /// What the state means, shown in the status legend and the inspector's info popover.
    var explanation: String {
        switch self {
        case .approved:
            return "Apple reviewed and accepted this asset. It can be live on the App Store or placed in new versions, Custom Product Pages and experiments."
        case .inReview:
            return "Submitted with a version or on its own and waiting for App Review. It can't be changed until review finishes."
        case .notSubmitted:
            return "Uploaded and processed, but never sent for review. Nobody sees it on the App Store yet. In App Store Connect it shows an \"Add for Review\" link."
        case .processing:
            return "Apple is still ingesting the file: checking dimensions and transcoding video. This usually takes a few seconds to a few minutes."
        case .rejected:
            return "App Review or Apple's processing rejected this asset, often for wrong dimensions, a corrupted file or a guideline issue."
        case .archived:
            return "Belonged to an older version that has been replaced. It stays in the library for history, but isn't used by the current version."
        case .other:
            return "A state this app doesn't recognize yet. The exact value Apple returned is shown as \"State\" in the asset details."
        }
    }

    /// The next step for the user, if there is one.
    var nextStep: String? {
        switch self {
        case .approved: return nil
        case .inReview: return "Wait for the review result; it appears here after reload."
        case .notSubmitted: return "Open it in App Store Connect and choose Add for Review, or attach it to a version you're submitting."
        case .processing: return "Reload in a minute. If it's still processing after ~10 minutes, delete and upload it again."
        case .rejected: return "Check the file against the accepted sizes (ruler button in the header), fix it and upload a replacement."
        case .archived: return "Nothing to do. You can reuse it only by uploading it again."
        case .other: return "Open it in App Store Connect to see its status there."
        }
    }

    init(rawState: String?) {
        let s = (rawState ?? "").uppercased()
        if s.contains("ARCHIVED") || s.contains("REPLACED") {
            self = .archived
        } else if s.contains("APPROVED") || s == "READY_FOR_DISTRIBUTION" || s == "LIVE" {
            self = .approved
        } else if s.contains("REJECT") || s.contains("FAILED") || s.contains("INVALID") {
            self = .rejected
        } else if s.contains("REVIEW") || s == "SUBMITTED" {
            self = .inReview
        } else if s.contains("PROCESSING") || s.contains("UPLOAD_PENDING") || s == "AWAITING_UPLOAD" {
            self = .processing
        } else if s.contains("PREPARE") || s.contains("COMPLETE") || s.contains("READY_FOR_SUBMISSION") {
            self = .notSubmitted
        } else {
            self = .other
        }
    }
}

struct LibraryAsset: Identifiable, Sendable, Hashable {
    let id: String
    let kind: AssetMediaKind
    let name: String
    let rawState: String?
    let status: AssetStatus
    let createdDate: Date?
    let width: Int?
    let height: Int?
    let fileSize: Int?
    let category: String?
    let usage: AssetUsage
    /// Only for screenshots and app previews.
    let deviceClass: AssetDeviceClass?
    let placementType: String?
    let thumbnailTemplate: String?
    let attributes: [String: JSONValue]

    /// Apple keeps every asset that was ever sent to App Review: deleting it returns
    /// 409 STATE_ERROR.ASSET_PREVIOUSLY_SUBMITTED_FOR_REVIEW. Only never-submitted assets can go.
    var canDelete: Bool {
        switch status {
        case .approved, .inReview, .archived: return false
        case .notSubmitted, .processing, .rejected, .other: return true
        }
    }

    var dimensionsText: String? {
        guard let width, let height else { return nil }
        return "\(width) × \(height)"
    }

    /// Fills Apple's `{w}x{h}bb.{f}` template for a thumbnail of roughly `maxSide` points.
    func thumbnailURL(maxSide: Int) -> URL? {
        guard let template = thumbnailTemplate else { return nil }
        let (w, h): (Int, Int)
        if let width, let height, width > 0, height > 0 {
            let scale = Double(maxSide) / Double(max(width, height))
            (w, h) = (max(Int(Double(width) * scale), 1), max(Int(Double(height) * scale), 1))
        } else {
            (w, h) = (maxSide, maxSide)
        }
        let filled = template
            .replacingOccurrences(of: "{w}", with: String(w))
            .replacingOccurrences(of: "{h}", with: String(h))
            .replacingOccurrences(of: "{f}", with: "png")
            .replacingOccurrences(of: "{c}", with: "bb")
        return URL(string: filled)
    }

    private static let dateParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    private static let dateParserNoFraction = ISO8601DateFormatter()

    init(resource: LooseResource, kind: AssetMediaKind) {
        id = resource.id
        self.kind = kind
        attributes = resource.attributes ?? [:]

        // Image payloads nest the rendition under one of these; videos expose a preview frame.
        let asset = resource.attr("imageAsset", "asset", "previewFrameImage", "previewImage", "videoAsset")
        let rendition = asset?["image"] ?? asset

        name = resource.attr("fileName", "referenceName", "name", "title")?.string
            ?? "\(kind == .image ? "Image" : "Video") \(resource.id.prefix(8))"
        let stateValue = resource.attr("state", "assetState", "reviewState", "assetDeliveryState")
        rawState = stateValue?["state"]?.string ?? stateValue?.string
        status = AssetStatus(rawState: rawState)
        let dateString = resource.attr("createdDate", "uploadedDate", "creationDate", "lastModifiedDate")?.string
        createdDate = dateString.flatMap { Self.dateParser.date(from: $0) ?? Self.dateParserNoFraction.date(from: $0) }
        width = rendition?["width"]?.int ?? resource.attr("width")?.int
        height = rendition?["height"]?.int ?? resource.attr("height")?.int
        fileSize = resource.attr("fileSize", "sourceFileSize")?.int
        category = resource.attr("category", "assetCategory", "type")?.string
        placementType = resource.attr("placementType", "placementTypes")?.array?.compactMap(\.string).joined(separator: ", ")
            ?? resource.attr("placementType")?.string
        thumbnailTemplate = rendition?["templateUrl"]?.string

        (usage, deviceClass) = Self.classify(category: category, kind: kind, width: width, height: height)
    }

    /// Creative assets split by aspect ratio (header 21:9, search 3:2, universal 16:9 counts as
    /// header); screenshots and previews by media type, then device size.
    static func classify(category: String?, kind: AssetMediaKind, width: Int?, height: Int?) -> (AssetUsage, AssetDeviceClass?) {
        let cat = (category ?? "").uppercased()
        if cat.contains("CREATIVE") {
            guard let w = width, let h = height, h > 0 else { return (.other, nil) }
            let ratio = Double(max(w, h)) / Double(min(w, h))
            if abs(ratio - 1.5) < 0.02 { return (.searchResults, nil) }
            if ratio > 1.7 { return (.header, nil) }
            return (.other, nil)
        }
        if cat.contains("SCREENSHOT") || cat.isEmpty {
            let device = width.flatMap { w in height.map { AssetDeviceClass.from(width: w, height: $0) } } ?? .unknown
            return (kind == .video ? .appPreview : .screenshot, device)
        }
        return (.other, nil)
    }

    static func == (lhs: LibraryAsset, rhs: LibraryAsset) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// One entry of Apple's reference data: an accepted size/aspect for a set of placements.
struct AssetSpec: Identifiable, Sendable {
    let id: String
    let kind: AssetMediaKind
    let aspectRatio: String
    let dimensions: String
    let placements: [String]
}

enum AssetLibraryText {
    /// `PRODUCT_PAGE_HEADER_ASSET` → "Product Page Header Asset".
    static func humanize(_ raw: String) -> String {
        raw.split(separator: "_")
            .map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }
            .joined(separator: " ")
    }
}
