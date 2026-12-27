import Foundation
import AppKit

enum HeaderRowStatus: Equatable, Sendable {
    case idle
    case noLocal
    /// Has a file, but what's on App Store Connect hasn't been read, so an upload might replace something.
    case currentUnknown
    case readyNew
    case readyReplace
    case working(String)
    case placed
    case failed(String)
}

/// What's currently attached as the header on ASC for one localization.
struct ExistingHeader: Sendable {
    let placementID: String
    let kind: HeaderMediaKind
    let mediaID: String?
    let fileName: String?
    let mediaState: String?
    let placementState: String?
    let thumbnailTemplate: String?

    var thumbnailURL: URL? {
        guard let template = thumbnailTemplate else { return nil }
        return URL(string: template
            .replacingOccurrences(of: "{w}", with: "480")
            .replacingOccurrences(of: "{h}", with: "320")
            .replacingOccurrences(of: "{f}", with: "jpg")
            .replacingOccurrences(of: "{c}", with: "bb"))
    }
}

@Observable
final class HeaderLocaleRow: Identifiable {
    let id: String
    let locale: String
    let versionLocalizationID: String
    var existing: ExistingHeader?
    /// False until App Store Connect answered; `existing == nil` means "none" only when this is true.
    var isExistingKnown = false
    var local: LocalHeader?
    var status: HeaderRowStatus = .idle

    init(locale: String, versionLocalizationID: String) {
        self.id = locale
        self.locale = locale
        self.versionLocalizationID = versionLocalizationID
    }

    /// Ready to upload, including a failed row that still has its file.
    var isReady: Bool {
        guard local != nil, isExistingKnown else { return false }
        switch status {
        case .readyNew, .readyReplace, .failed: return true
        default: return false
        }
    }
}

@MainActor
@Observable
final class ProductPageHeaderViewModel {
    let placement: CreativePlacement
    private var placementType: String { placement.placementType }

    private let api: AppStoreConnectAPI
    private let appID: String

    private(set) var rows: [HeaderLocaleRow] = []
    private(set) var unmatchedFolders: [String] = []
    private(set) var folderURL: URL?
    private(set) var isLoadingExisting = false
    private(set) var isScanning = false
    private(set) var isUploading = false
    private(set) var hasLoadedExisting = false
    var errorMessage: String?
    var successMessage: String?
    /// Set by the view from the editor: placements can only change on an editable version.
    var isVersionEditable = true

    private var libraryID: String?
    /// Uploads where Apple refused our poster timecode and the default frame was used instead.
    private var posterFallbacks = 0
    private let maxConcurrentUploads = 2

    init(credentials: ProfileCredentials, appID: String, placement: CreativePlacement) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
        self.placement = placement
    }

    // MARK: - Derived

    var readyRows: [HeaderLocaleRow] { rows.filter(\.isReady) }
    var replaceCount: Int { readyRows.filter { $0.existing != nil }.count }
    var withHeaderCount: Int { rows.filter { $0.existing != nil }.count }
    var warningCount: Int { rows.filter { !($0.local?.validationWarnings.isEmpty ?? true) }.count }

    /// Distinct files among ready rows — what will actually be uploaded.
    var uniqueUploadCount: Int {
        let keys: [String] = readyRows.compactMap { row in
            guard let local = row.local else { return nil }
            return local.contentHash ?? local.fileURL.path
        }
        return Set(keys).count
    }

    // MARK: - Seeding & loading

    func seed(versionLocalizations: [(locale: String, id: String)]) {
        hasLoadedExisting = false
        let previous = Dictionary(uniqueKeysWithValues: rows.map { ($0.locale, $0) })
        rows = versionLocalizations
            .sorted { $0.locale < $1.locale }
            .map { loc in
                let row = HeaderLocaleRow(locale: loc.locale, versionLocalizationID: loc.id)
                if let old = previous[loc.locale], old.versionLocalizationID == loc.id {
                    row.local = old.local
                }
                return row
            }
        recomputeReadiness()
        // Another version has other rows, so match the chosen folder to them again.
        if folderURL != nil { Task { await scanFolder() } }
    }

    func loadExisting() async {
        guard !rows.isEmpty else { return }
        isLoadingExisting = true
        defer {
            isLoadingExisting = false
            hasLoadedExisting = true
            recomputeReadiness()
        }
        await withTaskGroup(of: Void.self) { group in
            var index = 0
            let rows = self.rows
            func add() {
                let row = rows[index]; index += 1
                group.addTask { @MainActor in await self.loadExisting(for: row) }
            }
            while index < min(6, rows.count) { add() }
            while await group.next() != nil {
                if index < rows.count { add() }
            }
        }
    }

    private func loadExisting(for row: HeaderLocaleRow) async {
        do {
            let envelope = try await api.fetchLocalizationPlacements(
                versionLocalizationID: row.versionLocalizationID,
                placementType: placementType
            )
            row.existing = envelope.data.first.map { Self.makeExisting($0, included: envelope.included) }
            row.isExistingKnown = true
        } catch {
            row.existing = nil
            row.isExistingKnown = false
            if errorMessage == nil { errorMessage = "Couldn't read current \(placement.title.lowercased()) assets: \(error.localizedDescription)" }
        }
    }

    private static func makeExisting(_ placement: LooseResource, included: [LooseResource]) -> ExistingHeader {
        let videoID = placement.relationshipID("video")
        let imageID = placement.relationshipID("image")
        let kind: HeaderMediaKind = videoID != nil ? .video : .image
        let mediaID = videoID ?? imageID
        let media = included.first { $0.id == mediaID }
        let thumb = media?.attr("previewFrameImage")?["image"]?["templateUrl"]?.string
            ?? media?.attr("imageAsset")?["templateUrl"]?.string
        return ExistingHeader(
            placementID: placement.id,
            kind: kind,
            mediaID: mediaID,
            fileName: media?.attr("fileName")?.string,
            mediaState: media?.attr("state")?.string,
            placementState: placement.attr("state")?.string,
            thumbnailTemplate: thumb
        )
    }

    // MARK: - Folder

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        panel.title = "Select the \(placement.title.lowercased()) folder (one subfolder per language)"
        if panel.runModal() == .OK, let url = panel.url {
            folderURL = url
            Task { await scanFolder() }
        }
    }

    func rescan() {
        Task { await scanFolder() }
    }

    private func scanFolder() async {
        guard let folderURL else { return }
        isScanning = true
        errorMessage = nil
        successMessage = nil
        defer { isScanning = false }
        do {
            let (found, unmatched) = try HeaderScanner.scan(rootFolder: folderURL, placement: placement, knownASCLocales: Set(rows.map(\.locale)))
            unmatchedFolders = unmatched

            // Inspect each distinct file once (hashing + poster matching are the slow parts).
            let distinct = Dictionary(found.values.map { ($0.fileURL, $0) }, uniquingKeysWith: { a, _ in a })
            var inspected: [URL: LocalHeader] = [:]
            // A few at a time: each inspection decodes 4K video frames.
            let pending = Array(distinct.values)
            await withTaskGroup(of: LocalHeader.self) { group in
                var index = 0
                while index < min(4, pending.count) {
                    let header = pending[index]; index += 1
                    group.addTask { await HeaderScanner.inspect(header) }
                }
                for await result in group {
                    inspected[result.fileURL] = result
                    if index < pending.count {
                        let header = pending[index]; index += 1
                        group.addTask { await HeaderScanner.inspect(header) }
                    }
                }
            }

            for row in rows {
                guard var header = found[row.locale] else {
                    row.local = nil
                    continue
                }
                if let details = inspected[header.fileURL] {
                    header.width = details.width
                    header.height = details.height
                    header.durationSeconds = details.durationSeconds
                    header.frameRate = details.frameRate
                    header.contentHash = details.contentHash
                    header.posterTimeCode = details.posterTimeCode
                }
                row.local = header
                if case .placed = row.status { row.status = .idle }
                if case .failed = row.status { row.status = .idle }
            }
            recomputeReadiness()

            let matched = rows.filter { $0.local != nil }.count
            var message = "Matched \(matched) language\(matched == 1 ? "" : "s")"
            if uniqueUploadCount < matched { message += " (\(uniqueUploadCount) distinct files)" }
            message += "."
            if !unmatched.isEmpty { message += " \(unmatched.count) folder\(unmatched.count == 1 ? "" : "s") not on this version." }
            successMessage = message
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recomputeReadiness() {
        for row in rows {
            switch row.status {
            case .working, .placed, .failed: continue
            default: break
            }
            if row.local == nil {
                row.status = .noLocal
            } else if !row.isExistingKnown {
                row.status = .currentUnknown
            } else {
                row.status = row.existing == nil ? .readyNew : .readyReplace
            }
        }
    }

    // MARK: - Upload

    /// Uploads each distinct file once, then attaches it to every localization that uses it.
    func uploadAll(onlyEmpty: Bool) async {
        guard isVersionEditable else {
            errorMessage = "This version can't be edited. Switch to the version in Prepare for Submission."
            return
        }
        guard !isUploading, !isLoadingExisting else { return }
        let targets = readyRows.filter { !onlyEmpty || $0.existing == nil }
        guard !targets.isEmpty else {
            successMessage = "Nothing to upload."
            return
        }
        isUploading = true
        errorMessage = nil
        successMessage = nil
        defer { isUploading = false }

        do {
            if libraryID == nil { libraryID = try await api.fetchAssetLibrary(appID: appID)?.id }
        } catch {
            errorMessage = "Couldn't open the Asset Library: \(error.localizedDescription)"
            return
        }
        guard let libraryID else {
            errorMessage = "This app has no Asset Library yet, so creative assets can't be uploaded."
            return
        }

        posterFallbacks = 0
        let groups = Dictionary(grouping: targets) { $0.local?.contentHash ?? $0.local?.fileURL.path ?? $0.locale }
        let batches = Array(groups.values)
        var placed = 0
        var failed = 0

        await withTaskGroup(of: (Int, Int).self) { group in
            var index = 0
            func add() {
                let batch = batches[index]; index += 1
                group.addTask { @MainActor in await self.upload(batch: batch, libraryID: libraryID) }
            }
            while index < min(maxConcurrentUploads, batches.count) { add() }
            while let (ok, bad) = await group.next() {
                placed += ok
                failed += bad
                if index < batches.count { add() }
            }
        }

        successMessage = "\(placement.title) set on \(placed) language\(placed == 1 ? "" : "s")"
            + (failed > 0 ? ", \(failed) failed." : ".")
            + " It's reviewed together with the version."
            + (posterFallbacks > 0 ? " Apple refused the poster frame for \(posterFallbacks) file\(posterFallbacks == 1 ? "" : "s"), so its default frame is used there." : "")
        if failed > 0 { errorMessage = "Some languages failed. See the red rows; Upload again retries only those." }
    }

    /// One file → one library asset → a placement on each row in `batch`.
    private func upload(batch: [HeaderLocaleRow], libraryID: String) async -> (Int, Int) {
        guard let header = batch.first?.local else { return (0, batch.count) }
        func mark(_ status: HeaderRowStatus) { batch.forEach { $0.status = status } }

        let mediaID: String
        let isProcessed: Bool
        do {
            mark(.working("Reading file…"))
            let data = try await Self.readFile(header.fileURL)
            mark(.working("Reserving…"))
            let reservation: AssetLibraryMediaReservation.Resource
            do {
                reservation = try await api.reserveAssetLibraryMedia(
                    kind: header.kind,
                    libraryID: libraryID,
                    fileName: header.fileName,
                    fileSize: data.count,
                    previewFrameTimeCode: header.posterTimeCode
                )
            } catch let APIError.httpError(status, body) where header.posterTimeCode != nil && (status == 409 || status == 422) && body.contains("previewFrameTimeCode") {
                // Apple doesn't document the timecode format; if ours is refused, upload with Apple's
                // default poster rather than failing the language, and say so.
                posterFallbacks += 1
                reservation = try await api.reserveAssetLibraryMedia(
                    kind: header.kind,
                    libraryID: libraryID,
                    fileName: header.fileName,
                    fileSize: data.count,
                    previewFrameTimeCode: nil
                )
            }
            mark(.working("Uploading \(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))…"))
            try await api.uploadAssetChunks(operations: reservation.attributes?.uploadOperations ?? [], fileData: data)
            try await api.commitAssetLibraryMedia(kind: header.kind, id: reservation.id)
            mediaID = reservation.id
            mark(.working("Apple is processing…"))
            isProcessed = try await waitUntilProcessed(kind: header.kind, id: mediaID)
        } catch {
            mark(.failed(Self.describe(error)))
            return (0, batch.count)
        }

        var ok = 0
        var bad = 0
        for row in batch {
            row.status = .working("Attaching…")
            do {
                try await attach(kind: header.kind, mediaID: mediaID, isProcessed: isProcessed, to: row)
                row.status = .placed
                ok += 1
            } catch {
                await loadExisting(for: row)
                row.status = .failed(Self.describe(error))
                bad += 1
            }
        }
        return (ok, bad)
    }

    /// Polls until Apple has ingested the upload (state leaves AWAITING_UPLOAD / UPLOAD_COMPLETE).
    /// Returns false if it's still processing when the wait ends.
    private func waitUntilProcessed(kind: HeaderMediaKind, id: String) async throws -> Bool {
        for _ in 0..<60 {
            let state = try await api.fetchAssetLibraryMediaItem(kind: kind, id: id)?.attr("state")?.string
            switch state {
            case "FAILED":
                throw HeaderUploadError.processingFailed
            case "AWAITING_UPLOAD", "UPLOAD_COMPLETE", nil:
                try await Task.sleep(nanoseconds: 5_000_000_000)
            default:
                return true
            }
        }
        // Still processing after ~5 min: try to attach anyway; ASC tracks placement processing itself.
        return false
    }

    /// Create the new placement first, then remove the old one, so a failure never leaves the
    /// localization without a header. ASC may allow only one header, so when it refuses a file it has
    /// finished processing, delete first and retry — and put the old one back if that fails too.
    private func attach(kind: HeaderMediaKind, mediaID: String, isProcessed: Bool, to row: HeaderLocaleRow) async throws {
        let current = try await api.fetchLocalizationPlacements(
            versionLocalizationID: row.versionLocalizationID,
            placementType: placementType
        ).data
        // The user was only asked about replacing what this screen showed.
        guard current.isEmpty || row.existing != nil else { throw HeaderUploadError.appearedMeanwhile }

        do {
            try await api.createPlacement(placementType: placementType, versionLocalizationID: row.versionLocalizationID, kind: kind, mediaID: mediaID)
            for old in current { try? await api.deletePlacement(id: old.id) }
        } catch let APIError.httpError(status, body) where (status == 409 || status == 422) && isProcessed && !current.isEmpty {
            let previous = current.map { Self.makeExisting($0, included: []) }
            // Without its media ID the old header couldn't be put back, so leave it alone.
            guard previous.allSatisfy({ $0.mediaID != nil }) else { throw APIError.httpError(statusCode: status, body: body) }
            do {
                for old in previous { try await api.deletePlacement(id: old.placementID) }
                try await api.createPlacement(placementType: placementType, versionLocalizationID: row.versionLocalizationID, kind: kind, mediaID: mediaID)
            } catch let refusal {
                try await restore(previous, on: row, after: refusal)
                throw refusal
            }
        }

        if let refreshed = try? await api.fetchLocalizationPlacements(versionLocalizationID: row.versionLocalizationID, placementType: placementType) {
            row.existing = refreshed.data.first.map { Self.makeExisting($0, included: refreshed.included) }
        } else {
            row.isExistingKnown = false
        }
    }

    /// Re-attaches the headers `attach` removed. Does nothing if the language still has one.
    private func restore(_ previous: [ExistingHeader], on row: HeaderLocaleRow, after refusal: Error) async throws {
        do {
            let current = try await api.fetchLocalizationPlacements(versionLocalizationID: row.versionLocalizationID, placementType: placementType).data
            guard current.isEmpty else { return }
            for old in previous {
                guard let mediaID = old.mediaID else { continue }
                try await api.createPlacement(placementType: placementType, versionLocalizationID: row.versionLocalizationID, kind: old.kind, mediaID: mediaID)
            }
        } catch {
            throw HeaderUploadError.notRestored(fileName: row.existing?.fileName, reason: Self.describe(refusal))
        }
    }

    // MARK: - Remove

    func removeHeader(from row: HeaderLocaleRow) async {
        guard let existing = row.existing else { return }
        row.status = .working("Removing…")
        do {
            try await api.deletePlacement(id: existing.placementID)
            row.existing = nil
            row.status = .idle
            recomputeReadiness()
        } catch {
            row.status = .failed(Self.describe(error))
        }
    }

    /// Reads off the main actor; header videos are tens of MB.
    @concurrent nonisolated private static func readFile(_ url: URL) async throws -> Data {
        try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func describe(_ error: Error) -> String {
        if case let APIError.httpError(status, body) = error {
            if let data = body.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: data),
               let first = parsed.errors.first {
                return "HTTP \(status): \(first.detail ?? first.title ?? first.code ?? "error")"
            }
            return "HTTP \(status)"
        }
        return error.localizedDescription
    }
}

enum HeaderUploadError: LocalizedError {
    case processingFailed
    case appearedMeanwhile
    case notRestored(fileName: String?, reason: String)

    var errorDescription: String? {
        switch self {
        case .processingFailed:
            return "Apple couldn't process this file. Check its size, 5–30 s length and 30/60 fps against the specs."
        case .appearedMeanwhile:
            return "This language got an asset in the meantime, so nothing was replaced. Upload again to replace it."
        case .notRestored(let fileName, let reason):
            return "The new asset was refused (\(reason)) and the old one\(fileName.map { ", \($0)," } ?? "") couldn't be put back. It's still in the Asset Library: attach it in App Store Connect."
        }
    }
}
