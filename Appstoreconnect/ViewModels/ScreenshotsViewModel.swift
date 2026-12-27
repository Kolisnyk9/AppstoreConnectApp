import Foundation
import os
import AppKit

private let logger = Logger(subsystem: "com.appstoreconnect", category: "Screenshots")

// MARK: - Row & Status

enum LocaleSyncStatus: Sendable, Equatable {
    case idle
    case noLocal
    case readyDirect           // ASC empty, will upload directly
    case readyMerge            // ASC has screenshots, user must resolve merge
    case uploading(current: Int, total: Int)
    case processing(remaining: Int)   // bytes uploaded; waiting for ASC asset pipeline to mark COMPLETE
    case stillProcessing(remaining: Int) // gave up watching; ASC is slow but nothing failed — refresh later
    case completed(count: Int)
    case failed(String)
}

@Observable
final class LocaleSyncRow: Identifiable {
    let id: String  // locale code
    let locale: String
    let versionLocalizationID: String
    var existing: [ScreenshotDisplayType: [AppScreenshotResource]] = [:]
    var existingSetIDs: [ScreenshotDisplayType: String] = [:]
    var incoming: [ScreenshotDisplayType: [LocalScreenshot]] = [:]
    var status: LocaleSyncStatus = .idle

    init(locale: String, versionLocalizationID: String) {
        self.id = locale
        self.locale = locale
        self.versionLocalizationID = versionLocalizationID
    }

    var hasAnyExisting: Bool { existing.values.contains { !$0.isEmpty } }
    var hasAnyIncoming: Bool { incoming.values.contains { !$0.isEmpty } }

    /// Screenshots currently living in the legacy iPad Pro 12.9" slot (`APP_IPAD_PRO_129`).
    /// These block ASC review with a "dimensions wrong" error and need to be deleted.
    var legacyScreenshots: [AppScreenshotResource] {
        var out: [AppScreenshotResource] = []
        for device in ScreenshotDisplayType.allCases where device.isLegacy {
            out.append(contentsOf: existing[device] ?? [])
        }
        return out
    }
    var hasLegacyScreenshots: Bool { !legacyScreenshots.isEmpty }

    /// Existing ASC screenshots that Apple flagged (FAILED state / non-empty errors).
    var problemScreenshots: [(device: ScreenshotDisplayType, slot: Int, screenshot: AppScreenshotResource)] {
        var out: [(ScreenshotDisplayType, Int, AppScreenshotResource)] = []
        for device in ScreenshotDisplayType.allCases {
            let list = existing[device] ?? []
            for (index, shot) in list.enumerated() where shot.isProblem {
                out.append((device, index + 1, shot))
            }
        }
        return out
    }
    var hasProblems: Bool { !problemScreenshots.isEmpty }

    /// Existing ASC screenshots still in Apple's pipeline — not COMPLETE, not FAILED.
    /// These are what ASC surfaces as "There are still screenshot uploads in progress".
    var pendingScreenshots: [(device: ScreenshotDisplayType, slot: Int, screenshot: AppScreenshotResource)] {
        var out: [(ScreenshotDisplayType, Int, AppScreenshotResource)] = []
        for device in ScreenshotDisplayType.allCases {
            let list = existing[device] ?? []
            for (index, shot) in list.enumerated() where shot.isPendingDelivery {
                out.append((device, index + 1, shot))
            }
        }
        return out
    }
    var hasPendingDelivery: Bool { !pendingScreenshots.isEmpty }
    var isFailedUpload: Bool {
        if case .failed = status { return true }
        return false
    }
    var needsAttention: Bool { hasProblems || isFailedUpload }
}

// MARK: - Bulk Merge

enum BulkAction: String, CaseIterable, Identifiable {
    case keep, replace
    var id: String { rawValue }
    var label: String { self == .keep ? "Keep existing" : "Replace with folder" }
    var opposite: BulkAction { self == .keep ? .replace : .keep }
}

// MARK: - Merge Choice

struct MergeSlotOption: Identifiable, Sendable {
    let id: String
    let device: ScreenshotDisplayType
    let slot: Int
    let existing: AppScreenshotResource?
    let incoming: LocalScreenshot?
    var useNew: Bool  // true = upload new (replace), false = keep existing
}

struct PendingMerge: Identifiable {
    let id: String  // locale
    let locale: String
    var slots: [MergeSlotOption]
}

// MARK: - ViewModel

@Observable
@MainActor
final class ScreenshotsViewModel {
    var rows: [LocaleSyncRow] = []
    var folderURL: URL?
    var folderPathDisplay: String = ""
    var isLoading = false
    var isSyncing = false
    var errorMessage: String?
    var successMessage: String?
    var pendingMerge: PendingMerge?
    private var mergeQueue: [String] = []

    /// Locales whose freshly committed screenshots are still in Apple's pipeline. A single background
    /// poller watches them so uploads for other locales aren't blocked waiting on ASC processing.
    private struct ProcessingWatch {
        var pendingIDs: Set<String>
        let total: Int
        let deadline: Date
    }
    /// Keyed by version localization ID, so a watch never carries over to another version's row.
    private var processingWatch: [String: ProcessingWatch] = [:]
    private var pollTask: Task<Void, Never>?
    /// How long to keep watching before handing off to "still processing — refresh later".
    /// ASC regularly takes several minutes per screenshot under load.
    private let processingWatchSeconds: TimeInterval = 20 * 60

    private let api: AppStoreConnectAPI

    /// The app record's platform. Decides which slots exist and which files the folder scan picks up —
    /// a macOS app takes `screen_N_mac.png` only, an iOS app takes everything but.
    let platform: AppPlatform

    /// Slots relevant to this app, in display order. Views iterate this rather than every case so a Mac
    /// app never renders iPhone/iPad sections.
    var displayTypes: [ScreenshotDisplayType] { ScreenshotDisplayType.all(for: platform) }

    /// Max locales uploaded in parallel. Each locale fans out to many API calls (reservation → chunks →
    /// commit → reorder, plus deletes on merge), so bursting too many in parallel triggers ASC's 429
    /// rate-limiter. The API layer retries 429 with exponential backoff, so this is a throttle, not a hard cap.
    private let maxConcurrentLocales = 2

    init(credentials: ProfileCredentials, platform: AppPlatform) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.platform = platform
    }

    // MARK: - Bounded Parallel

    /// Run `op` over `items` with at most `limit` tasks in flight at once. Returns results in completion order.
    @MainActor
    private func runBounded<T: Sendable>(
        _ items: [LocaleSyncRow],
        limit: Int,
        op: @MainActor @escaping (LocaleSyncRow) async -> T
    ) async -> [T] {
        guard !items.isEmpty else { return [] }
        var results: [T] = []
        results.reserveCapacity(items.count)
        await withTaskGroup(of: T.self) { group in
            var index = 0
            let initial = min(limit, items.count)
            while index < initial {
                let row = items[index]; index += 1
                group.addTask { @MainActor in await op(row) }
            }
            while let r = await group.next() {
                results.append(r)
                if index < items.count {
                    let row = items[index]; index += 1
                    group.addTask { @MainActor in await op(row) }
                }
            }
        }
        return results
    }

    // MARK: - Seeding & Loading

    /// Seed rows from the editor VM's version localizations. Resets all state.
    func seed(versionLocalizations: [(locale: String, id: String)]) {
        // On another version the watched screenshots don't exist.
        let ids = Set(versionLocalizations.map(\.id))
        processingWatch = processingWatch.filter { ids.contains($0.key) }
        rows = versionLocalizations
            .sorted { $0.locale < $1.locale }
            .map { LocaleSyncRow(locale: $0.locale, versionLocalizationID: $0.id) }
        // New rows know nothing about the chosen folder yet.
        if folderURL != nil { scanFolder() }
    }

    /// Fetch current ASC screenshot state for every seeded locale.
    func loadExistingScreenshots() async {
        guard !rows.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await withTaskGroup(of: (String, Result<(sets: [AppScreenshotSetResource], screenshots: [AppScreenshotResource]), Error>).self) { group in
            for row in rows {
                let locID = row.versionLocalizationID
                group.addTask { [api] in
                    do {
                        let result = try await api.fetchScreenshotSets(versionLocalizationID: locID)
                        return (locID, .success(result))
                    } catch {
                        return (locID, .failure(error))
                    }
                }
            }
            for await (locID, result) in group {
                // By localization, not locale: the version may have been switched while this was loading.
                guard let row = rows.first(where: { $0.versionLocalizationID == locID }) else { continue }
                switch result {
                case .success(let (sets, screenshots)):
                    applyFetchedSets(to: row, sets: sets, screenshots: screenshots)
                case .failure(let error):
                    row.status = .failed(error.localizedDescription)
                }
            }
        }
        recomputeReadiness()
    }

    private func applyFetchedSets(to row: LocaleSyncRow, sets: [AppScreenshotSetResource], screenshots: [AppScreenshotResource]) {
        row.existing = [:]
        row.existingSetIDs = [:]
        let screenshotsByID = Dictionary(uniqueKeysWithValues: screenshots.map { ($0.id, $0) })
        for set in sets {
            guard let displayTypeRaw = set.attributes.screenshotDisplayType,
                  let device = ScreenshotDisplayType(rawValue: displayTypeRaw) else { continue }
            row.existingSetIDs[device] = set.id
            let orderedScreenshots: [AppScreenshotResource] = (set.relationships?.appScreenshots?.data ?? [])
                .compactMap { screenshotsByID[$0.id] }
            row.existing[device] = orderedScreenshots
        }
    }

    // MARK: - Folder Scan

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        panel.title = "Select localizations folder"
        if panel.runModal() == .OK, let url = panel.url {
            applyFolder(url)
        }
    }

    func applyFolder(_ url: URL) {
        folderURL = url
        folderPathDisplay = url.path
        errorMessage = nil
        successMessage = nil
        scanFolder()
    }

    private func scanFolder() {
        guard let url = folderURL else { return }
        let knownLocales = Set(rows.map(\.locale))
        do {
            let scanned = try ScreenshotScanner.scan(rootFolder: url, knownASCLocales: knownLocales, platform: platform)
            for row in rows {
                let files = scanned[row.locale] ?? []
                var byDevice: [ScreenshotDisplayType: [LocalScreenshot]] = [:]
                for file in files {
                    byDevice[file.device, default: []].append(file)
                }
                for key in byDevice.keys {
                    byDevice[key]?.sort { $0.slot < $1.slot }
                }
                row.incoming = byDevice
            }
            recomputeReadiness()
            let matched = rows.filter { $0.hasAnyIncoming }.count
            successMessage = "Matched \(matched) locale\(matched == 1 ? "" : "s") from folder."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recomputeReadiness() {
        for row in rows {
            if case .failed = row.status { continue }
            if processingWatch[row.versionLocalizationID] != nil { continue }
            if !row.hasAnyIncoming {
                row.status = .noLocal
            } else if row.hasAnyExisting {
                row.status = .readyMerge
            } else {
                row.status = .readyDirect
            }
        }
        sortRows()
    }

    private func sortRows() {
        rows.sort { lhs, rhs in
            let lp = sortPriority(for: lhs)
            let rp = sortPriority(for: rhs)
            if lp != rp { return lp < rp }
            return lhs.locale < rhs.locale
        }
    }

    private func sortPriority(for row: LocaleSyncRow) -> Int {
        // Anything that needs attention (ASC-flagged problems or failed uploads) floats to the very top.
        if row.needsAttention { return 0 }
        // Legacy-slot screenshots cause dimension-mismatch errors on ASC — same priority as problems.
        if row.hasLegacyScreenshots { return 0 }
        // Rows with screenshots still in Apple's pipeline are what ASC blocks submission on — show them next.
        if row.hasPendingDelivery { return 1 }
        switch row.status {
        case .readyMerge: return 2
        case .uploading: return 3
        case .processing: return 3
        case .stillProcessing: return 1
        case .readyDirect: return 4
        case .failed: return 0
        case .completed: return 5
        case .idle, .noLocal: return 6
        }
    }

    // MARK: - Sync

    /// Handle every ready locale: direct-upload empty targets, then walk merge-required ones through the merge sheet.
    func syncAll() async {
        isSyncing = true
        errorMessage = nil
        successMessage = nil

        let directRows = rows.filter { $0.status == .readyDirect }
        let directResults = await runBounded(directRows, limit: maxConcurrentLocales) { [weak self] row -> Bool in
            guard let self else { return false }
            do {
                try await self.upload(row: row, useExistingSet: nil)
                return true
            } catch {
                row.status = .failed(error.localizedDescription)
                return false
            }
        }
        let successCount = directResults.filter { $0 }.count
        let failCount = directResults.count - successCount

        mergeQueue = rows.filter { $0.status == .readyMerge }.map(\.locale)

        if mergeQueue.isEmpty {
            isSyncing = false
            if failCount == 0 {
                successMessage = successCount == 0
                    ? "Nothing to sync."
                    : "Uploaded screenshots for \(successCount) locale\(successCount == 1 ? "" : "s")."
            } else {
                errorMessage = "Uploaded \(successCount), failed \(failCount). See per-locale errors."
            }
            return
        }

        if successCount > 0 {
            successMessage = "Uploaded \(successCount) empty locale\(successCount == 1 ? "" : "s"). Resolving \(mergeQueue.count) merge\(mergeQueue.count == 1 ? "" : "s")…"
        } else {
            successMessage = "Resolving \(mergeQueue.count) merge\(mergeQueue.count == 1 ? "" : "s")…"
        }
        advanceMergeQueue()
    }

    /// Begin sync for a single locale. If it needs merge, populate `pendingMerge` so the view presents the sheet.
    func syncLocale(_ row: LocaleSyncRow) async {
        if row.status == .readyDirect {
            await performDirectUpload(row: row)
        } else if row.status == .readyMerge {
            pendingMerge = buildMergeOptions(for: row)
        }
    }

    private func performDirectUpload(row: LocaleSyncRow) async {
        do {
            try await upload(row: row, useExistingSet: nil)
        } catch {
            row.status = .failed(error.localizedDescription)
        }
    }

    func buildMergeOptions(for row: LocaleSyncRow) -> PendingMerge {
        var slots: [MergeSlotOption] = []
        for device in displayTypes {
            let existing = row.existing[device] ?? []
            let incoming = row.incoming[device] ?? []
            let maxSlot = max(existing.count, incoming.map(\.slot).max() ?? 0)
            guard maxSlot > 0 else { continue }
            for slotIndex in 1...maxSlot {
                let existingAtSlot: AppScreenshotResource? = existing.indices.contains(slotIndex - 1) ? existing[slotIndex - 1] : nil
                let incomingAtSlot = incoming.first(where: { $0.slot == slotIndex })
                let hasBoth = existingAtSlot != nil && incomingAtSlot != nil
                slots.append(MergeSlotOption(
                    id: "\(device.rawValue)|\(slotIndex)",
                    device: device,
                    slot: slotIndex,
                    existing: existingAtSlot,
                    incoming: incomingAtSlot,
                    useNew: hasBoth ? true : (incomingAtSlot != nil)
                ))
            }
        }
        return PendingMerge(id: row.locale, locale: row.locale, slots: slots)
    }

    /// Apply a resolved merge: delete existing where replaced, upload new selections, reorder.
    func applyMerge(_ merge: PendingMerge) async {
        guard let row = rows.first(where: { $0.locale == merge.locale }) else { return }
        pendingMerge = nil
        isSyncing = true

        do {
            try await executeMerge(row: row, slots: merge.slots)
        } catch {
            row.status = .failed(error.localizedDescription)
        }

        if !mergeQueue.isEmpty {
            advanceMergeQueue()
        } else {
            isSyncing = false
            successMessage = "Sync complete."
            sortRows()
        }
    }

    /// Cancel the merge sheet. If we're mid-batch this also stops the queue.
    func cancelMerge() {
        pendingMerge = nil
        let wasBatch = !mergeQueue.isEmpty
        mergeQueue = []
        if wasBatch {
            isSyncing = false
            successMessage = "Sync stopped. Click Merge… on a locale to resume individually."
        }
    }

    // MARK: - Bulk Merge

    var mergePendingRows: [LocaleSyncRow] {
        rows.filter { $0.status == .readyMerge }
    }

    /// Apply a uniform decision to every merge-pending locale.
    /// - Parameters:
    ///   - selected: locales that receive `selectedAction`; every other merge-pending locale receives the opposite action.
    ///   - selectedAction: the action to apply to `selected`.
    func applyBulkMerge(selected: Set<String>, selectedAction: BulkAction) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }

        let pending = mergePendingRows

        enum BulkOutcome: Sendable { case replaced, kept, failed }

        let outcomes = await runBounded(pending, limit: maxConcurrentLocales) { [weak self] row -> BulkOutcome in
            guard let self else { return .failed }
            let isSelected = selected.contains(row.locale)
            let action: BulkAction = isSelected ? selectedAction : selectedAction.opposite
            switch action {
            case .keep:
                row.status = .completed(count: 0)
                return .kept
            case .replace:
                let merge = self.buildMergeOptions(for: row)
                do {
                    try await self.executeMerge(row: row, slots: merge.slots)
                    return .replaced
                } catch {
                    row.status = .failed(error.localizedDescription)
                    return .failed
                }
            }
        }
        let replaced = outcomes.filter { $0 == .replaced }.count
        let kept = outcomes.filter { $0 == .kept }.count
        let errors = outcomes.filter { $0 == .failed }.count

        var parts: [String] = []
        if replaced > 0 { parts.append("replaced \(replaced)") }
        if kept > 0 { parts.append("kept \(kept)") }
        if errors > 0 { parts.append("\(errors) failed") }
        successMessage = parts.isEmpty ? "Nothing to apply." : "Bulk merge: " + parts.joined(separator: ", ") + "."
    }

    // MARK: - Problem Recovery

    /// Total count of problem screenshots (across locales) that have a matching local file available to replace them.
    var recoverableProblemCount: Int {
        var n = 0
        for row in rows {
            for (device, slot, _) in row.problemScreenshots {
                if row.incoming[device]?.contains(where: { $0.slot == slot }) == true {
                    n += 1
                }
            }
        }
        return n
    }

    /// Total problem + failed-upload locales that would be targeted by "Fix Problems".
    var attentionRowCount: Int { rows.filter(\.needsAttention).count }

    /// Flat list of every ASC screenshot still in Apple's pipeline (non-COMPLETE, non-FAILED).
    /// These are exactly what ASC means by "There are still screenshot uploads in progress".
    var pendingDeliveryItems: [(locale: String, device: ScreenshotDisplayType, slot: Int, state: String, fileName: String)] {
        var out: [(String, ScreenshotDisplayType, Int, String, String)] = []
        for row in rows {
            for (device, slot, shot) in row.pendingScreenshots {
                out.append((row.locale, device, slot, shot.deliveryStateLabel, shot.attributes.fileName ?? "—"))
            }
        }
        return out
    }
    var pendingDeliveryCount: Int { pendingDeliveryItems.count }

    // MARK: - Delete All

    /// Count of ASC screenshots currently held across all locales. For the delete-all confirmation.
    var totalExistingCount: Int {
        rows.reduce(0) { sum, row in
            sum + row.existing.values.reduce(0) { $0 + $1.count }
        }
    }

    var localesWithExistingCount: Int {
        rows.filter(\.hasAnyExisting).count
    }

    var legacyScreenshotCount: Int {
        rows.reduce(0) { sum, row in sum + row.legacyScreenshots.count }
    }
    var localesWithLegacyCount: Int {
        rows.filter(\.hasLegacyScreenshots).count
    }

    /// Delete only the screenshots in cleanup-only legacy slots (iPhone 6.5" APP_IPHONE_65 and
    /// iPad 12.9" APP_IPAD_PRO_129). These cause "dimensions wrong" errors on ASC and often can't be
    /// removed through ASC's web UI. Current upload-target screenshots (6.9", iPad 13") are left untouched.
    func deleteLegacyScreenshots() async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }

        let targets = rows.filter(\.hasLegacyScreenshots)
        guard !targets.isEmpty else {
            successMessage = "No legacy screenshots found."
            return
        }

        let results = await runBounded(targets, limit: maxConcurrentLocales) { [weak self] row -> (deleted: Int, failed: Int) in
            guard let self else { return (0, 0) }
            let legacyCount = row.legacyScreenshots.count
            row.status = .uploading(current: 0, total: legacyCount)
            var deleted = 0
            var failed = 0
            // Delete the whole set per legacy device. Set deletion cascades to its screenshots and, unlike
            // per-screenshot DELETE, reliably clears assets stuck in a FAILED delivery state (the ones ASC's
            // web UI refuses to remove). Fall back to per-screenshot deletion when no set ID is known.
            for device in ScreenshotDisplayType.allCases where device.isLegacy {
                let shots = row.existing[device] ?? []
                if shots.isEmpty { continue }
                if let setID = row.existingSetIDs[device] {
                    do {
                        try await self.api.deleteScreenshotSet(screenshotSetID: setID)
                        deleted += shots.count
                    } catch {
                        failed += shots.count
                        logger.error("Legacy set delete failed for \(row.locale) set \(setID): \(error.localizedDescription)")
                    }
                } else {
                    for shot in shots {
                        do {
                            try await self.api.deleteScreenshot(screenshotID: shot.id)
                            deleted += 1
                        } catch {
                            failed += 1
                            logger.error("Legacy delete failed for \(row.locale) shot \(shot.id): \(error.localizedDescription)")
                        }
                    }
                }
                row.status = .uploading(current: deleted, total: legacyCount)
            }
            // Clear legacy entries in place
            for device in ScreenshotDisplayType.allCases where device.isLegacy {
                row.existing[device] = nil
                row.existingSetIDs[device] = nil
            }
            return (deleted, failed)
        }

        let totalDeleted = results.reduce(0) { $0 + $1.deleted }
        let totalFailed = results.reduce(0) { $0 + $1.failed }

        await loadExistingScreenshots()

        if totalFailed == 0 {
            successMessage = "Deleted \(totalDeleted) legacy screenshot\(totalDeleted == 1 ? "" : "s")."
        } else {
            errorMessage = "Deleted \(totalDeleted) legacy, \(totalFailed) failed. See logs."
        }
    }

    /// Wipe every screenshot on every locale for this version. Destructive — caller should confirm first.
    /// Uses idempotent DELETE (404-tolerant) so stale IDs don't block progress. After completion, refreshes
    /// ASC state so any lingering entries are reflected.
    func deleteAllScreenshots() async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }

        let targets = rows.filter(\.hasAnyExisting)
        guard !targets.isEmpty else {
            successMessage = "No screenshots to delete."
            return
        }

        let results = await runBounded(targets, limit: maxConcurrentLocales) { [weak self] row -> (deleted: Int, failed: Int) in
            guard let self else { return (0, 0) }
            let total = row.existing.values.reduce(0) { $0 + $1.count }
            row.status = .uploading(current: 0, total: total)
            var deleted = 0
            var failed = 0
            // Delete every section (display type) by whole set. Set deletion cascades to its screenshots and,
            // unlike per-screenshot DELETE, reliably clears assets stuck in a FAILED delivery state. Covers
            // current and legacy slots alike. Falls back to per-screenshot deletion when no set ID is known.
            let devices = Set(row.existing.keys).union(row.existingSetIDs.keys)
            for device in devices {
                let shots = row.existing[device] ?? []
                if let setID = row.existingSetIDs[device] {
                    do {
                        try await self.api.deleteScreenshotSet(screenshotSetID: setID)
                        deleted += shots.count
                    } catch {
                        failed += shots.count
                        logger.error("Delete-all set failed for \(row.locale) set \(setID): \(error.localizedDescription)")
                    }
                } else {
                    for shot in shots {
                        do {
                            try await self.api.deleteScreenshot(screenshotID: shot.id)
                            deleted += 1
                        } catch {
                            failed += 1
                            logger.error("Delete-all failed for \(row.locale) shot \(shot.id): \(error.localizedDescription)")
                        }
                    }
                }
                row.status = .uploading(current: deleted, total: total)
            }
            row.existing = [:]
            row.existingSetIDs = [:]
            row.status = row.hasAnyIncoming ? .readyDirect : .noLocal
            return (deleted, failed)
        }

        let totalDeleted = results.reduce(0) { $0 + $1.deleted }
        let totalFailed = results.reduce(0) { $0 + $1.failed }

        // Refresh so any screenshots Apple hadn't purged yet are reflected (and any that we missed come back into view).
        await loadExistingScreenshots()

        if totalFailed == 0 {
            successMessage = "Deleted \(totalDeleted) screenshot\(totalDeleted == 1 ? "" : "s")."
        } else {
            errorMessage = "Deleted \(totalDeleted), \(totalFailed) failed. See logs."
        }
    }

    /// Replace only the ASC-flagged problem screenshots using the matching local files. Also retries direct-upload
    /// failed rows where ASC is still empty. Does not open the merge sheet.
    func retryProblems() async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer { isSyncing = false }

        var replaced = 0
        var noLocalMatch = 0
        var errors = 0
        var retriedDirect = 0

        // Pass 1: per-screenshot replacement for ASC-flagged problems.
        for row in rows where row.hasProblems {
            for (device, slot, problemShot) in row.problemScreenshots {
                guard let setID = row.existingSetIDs[device] else { continue }
                guard let localFile = row.incoming[device]?.first(where: { $0.slot == slot }) else {
                    noLocalMatch += 1
                    continue
                }
                do {
                    try ScreenshotDimensions.validate([localFile])
                    try await api.deleteScreenshot(screenshotID: problemShot.id)
                    _ = try await uploadSingle(file: localFile, setID: setID)
                    replaced += 1
                } catch {
                    errors += 1
                    logger.error("Fix-problem failed for \(row.locale) slot \(slot): \(error.localizedDescription)")
                }
            }
        }

        // Pass 2: retry rows whose upload previously failed *and* that have no existing ASC screenshots
        // (so a clean direct upload will resolve them without needing a merge).
        let retryableFailed = rows.filter { $0.isFailedUpload && !$0.hasAnyExisting && $0.hasAnyIncoming }
        let retryResults = await runBounded(retryableFailed, limit: maxConcurrentLocales) { [weak self] row -> Bool in
            guard let self else { return false }
            row.status = .readyDirect
            do {
                try await self.upload(row: row, useExistingSet: nil)
                return true
            } catch {
                row.status = .failed(error.localizedDescription)
                return false
            }
        }
        retriedDirect = retryResults.filter { $0 }.count
        errors += retryResults.filter { !$0 }.count

        // Refresh ASC state so problem flags clear and the list re-sorts.
        await loadExistingScreenshots()

        var parts: [String] = []
        if replaced > 0 { parts.append("replaced \(replaced)") }
        if retriedDirect > 0 { parts.append("re-uploaded \(retriedDirect) failed") }
        if noLocalMatch > 0 { parts.append("\(noLocalMatch) had no local match") }
        if errors > 0 { parts.append("\(errors) still failing") }
        if parts.isEmpty {
            successMessage = "No problems to fix."
        } else {
            successMessage = "Fixed: " + parts.joined(separator: ", ") + "."
        }
    }

    private func advanceMergeQueue() {
        while let next = mergeQueue.first {
            mergeQueue.removeFirst()
            if let row = rows.first(where: { $0.locale == next && $0.status == .readyMerge }) {
                pendingMerge = buildMergeOptions(for: row)
                return
            }
        }
        // queue drained
        isSyncing = false
        successMessage = "Sync complete."
        sortRows()
    }

    // MARK: - Upload Implementations

    private func upload(row: LocaleSyncRow, useExistingSet: [ScreenshotDisplayType: String]?) async throws {
        let devicesToUpload = row.incoming.keys.sorted { $0.rawValue < $1.rawValue }
        let totalFiles = row.incoming.values.reduce(0) { $0 + $1.count }
        var uploadedCount = 0
        try ScreenshotDimensions.validate(row.incoming.values.flatMap { $0 })
        var allCommittedIDs: [String] = []
        row.status = .uploading(current: 0, total: totalFiles)

        for device in devicesToUpload {
            let files = row.incoming[device] ?? []
            guard !files.isEmpty else { continue }

            let setID: String
            if let existing = useExistingSet?[device] ?? row.existingSetIDs[device] {
                setID = existing
            } else {
                let set = try await api.createScreenshotSet(
                    versionLocalizationID: row.versionLocalizationID,
                    displayType: device.rawValue
                )
                setID = set.id
                row.existingSetIDs[device] = setID
            }

            var uploadedIDs: [String] = []
            for file in files {
                let id = try await uploadSingle(file: file, setID: setID)
                uploadedIDs.append(id)
                allCommittedIDs.append(id)
                uploadedCount += 1
                row.status = .uploading(current: uploadedCount, total: totalFiles)
            }
            // Reorder the set to reflect slot order we just uploaded.
            if uploadedIDs.count > 1 {
                try? await api.reorderScreenshots(screenshotSetID: setID, orderedIDs: uploadedIDs)
            }
        }

        // Hand off to the background poller; don't hold an upload slot while Apple processes.
        watchProcessing(row: row, screenshotIDs: allCommittedIDs, total: totalFiles)
    }

    private func uploadSingle(file: LocalScreenshot, setID: String) async throws -> String {
        let data = try Data(contentsOf: file.fileURL)
        let reservation = try await api.createScreenshotReservation(
            screenshotSetID: setID,
            fileName: file.fileName,
            fileSize: data.count
        )
        let operations = reservation.attributes.uploadOperations ?? []
        try await api.uploadAssetChunks(operations: operations, fileData: data)
        let checksum = ChecksumHelper.md5Hex(of: data)
        try await api.commitScreenshot(screenshotID: reservation.id, sourceChecksum: checksum)
        logger.info("Uploaded \(file.fileName) for set \(setID)")
        return reservation.id
    }

    private func executeMerge(row: LocaleSyncRow, slots: [MergeSlotOption]) async throws {
        try ScreenshotDimensions.validate(slots.compactMap { $0.useNew ? $0.incoming : nil })
        let byDevice = Dictionary(grouping: slots, by: { $0.device })
        let total = slots.filter(\.useNew).count + slots.filter { !$0.useNew && $0.existing != nil && $0.incoming != nil }.count
        var done = 0
        var allCommittedIDs: [String] = []
        row.status = .uploading(current: 0, total: max(total, 1))

        for (device, deviceSlots) in byDevice {
            guard let setID = row.existingSetIDs[device] else {
                // No existing set for this device; just upload the new ones.
                let newFiles = deviceSlots.compactMap { $0.useNew ? $0.incoming : nil }
                if newFiles.isEmpty { continue }
                let set = try await api.createScreenshotSet(
                    versionLocalizationID: row.versionLocalizationID,
                    displayType: device.rawValue
                )
                var ids: [String] = []
                for file in newFiles.sorted(by: { $0.slot < $1.slot }) {
                    let id = try await uploadSingle(file: file, setID: set.id)
                    ids.append(id)
                    allCommittedIDs.append(id)
                    done += 1
                    row.status = .uploading(current: done, total: max(total, 1))
                }
                if ids.count > 1 {
                    try? await api.reorderScreenshots(screenshotSetID: set.id, orderedIDs: ids)
                }
                row.existingSetIDs[device] = set.id
                continue
            }

            // Delete existing that the user is replacing. DELETE is idempotent at the API layer — 404 is
            // swallowed there (Apple auto-purges FAILED screenshots, so cached IDs can legitimately be gone).
            for slot in deviceSlots where slot.useNew {
                if let existing = slot.existing {
                    try await api.deleteScreenshot(screenshotID: existing.id)
                }
            }

            // Upload the new ones.
            var newUploadIDs: [Int: String] = [:]
            for slot in deviceSlots.sorted(by: { $0.slot < $1.slot }) where slot.useNew {
                if let file = slot.incoming {
                    let id = try await uploadSingle(file: file, setID: setID)
                    newUploadIDs[slot.slot] = id
                    allCommittedIDs.append(id)
                    done += 1
                    row.status = .uploading(current: done, total: max(total, 1))
                }
            }

            // Build final ordered list of screenshot IDs for this set.
            var finalIDs: [String] = []
            for slot in deviceSlots.sorted(by: { $0.slot < $1.slot }) {
                if slot.useNew, let id = newUploadIDs[slot.slot] {
                    finalIDs.append(id)
                } else if let existing = slot.existing {
                    finalIDs.append(existing.id)
                }
            }
            if finalIDs.count > 1 {
                try? await api.reorderScreenshots(screenshotSetID: setID, orderedIDs: finalIDs)
            }
        }

        watchProcessing(row: row, screenshotIDs: allCommittedIDs, total: total)
    }

    // MARK: - Processing Watch

    private func watchProcessing(row: LocaleSyncRow, screenshotIDs: [String], total: Int) {
        guard !screenshotIDs.isEmpty else {
            row.status = .completed(count: total)
            return
        }
        // The version was switched during the upload, and nothing shows this row any more.
        guard rows.contains(where: { $0 === row }) else { return }
        processingWatch[row.versionLocalizationID] = ProcessingWatch(
            pendingIDs: Set(screenshotIDs),
            total: total,
            deadline: Date().addingTimeInterval(processingWatchSeconds)
        )
        row.status = .processing(remaining: screenshotIDs.count)
        if pollTask == nil {
            pollTask = Task { [weak self] in
                await self?.runProcessingPoller()
            }
        }
    }

    /// One loop for every watched locale. Uses the per-locale screenshot-sets endpoint (which our JWT scope
    /// allows) instead of the top-level `filter[id]` list endpoint, which returns 403 for many API-key roles.
    /// Each poll also refreshes `row.existing`, so the UI and "Fix Problems" see what's actually on ASC.
    private func runProcessingPoller() async {
        defer { pollTask = nil }
        while !processingWatch.isEmpty {
            // ~1 request/sec across all watched locales keeps us well under ASC's hourly rate limit.
            let interval = max(10.0, Double(processingWatch.count))
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            if Task.isCancelled { return }

            for id in Array(processingWatch.keys).sorted() {
                guard var watch = processingWatch[id],
                      let row = rows.first(where: { $0.versionLocalizationID == id }) else {
                    processingWatch[id] = nil
                    continue
                }
                let locale = row.locale
                let sets: [AppScreenshotSetResource]
                let shots: [AppScreenshotResource]
                do {
                    (sets, shots) = try await api.fetchScreenshotSets(versionLocalizationID: row.versionLocalizationID)
                } catch {
                    logger.warning("Poll failed for \(locale): \(error.localizedDescription)")
                    continue
                }
                // Switched to another version while this was loading.
                guard processingWatch[id] != nil, rows.contains(where: { $0 === row }) else { continue }
                applyFetchedSets(to: row, sets: sets, screenshots: shots)

                let byID = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0) })
                var failed = 0
                var states: [String: Int] = [:]
                for shotID in watch.pendingIDs {
                    guard let shot = byID[shotID] else {
                        // Gone — Apple purges screenshots whose processing failed.
                        watch.pendingIDs.remove(shotID)
                        failed += 1
                        continue
                    }
                    let state = shot.deliveryStateLabel
                    states[state, default: 0] += 1
                    if shot.isComplete {
                        watch.pendingIDs.remove(shotID)
                    } else if shot.isProblem {
                        watch.pendingIDs.remove(shotID)
                        failed += 1
                        logger.error("ASC rejected \(shot.attributes.fileName ?? shotID) in \(locale): \(shot.problemSummary ?? "unknown")")
                    }
                }
                logger.info("Processing \(locale): \(watch.pendingIDs.count) pending, \(failed) failed, states=\(states)")

                if failed > 0 {
                    processingWatch[id] = nil
                    row.status = .failed("\(failed) screenshot\(failed == 1 ? "" : "s") failed ASC processing — use Fix Problems.")
                } else if watch.pendingIDs.isEmpty {
                    processingWatch[id] = nil
                    row.status = .completed(count: watch.total)
                } else if Date() >= watch.deadline {
                    processingWatch[id] = nil
                    row.status = .stillProcessing(remaining: watch.pendingIDs.count)
                } else {
                    processingWatch[id] = watch
                    row.status = .processing(remaining: watch.pendingIDs.count)
                }
            }
            sortRows()
        }
    }
}
