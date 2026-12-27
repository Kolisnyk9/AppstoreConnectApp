import Foundation
import os
import AppKit

private let logger = Logger(subsystem: "com.appstoreconnect", category: "AppPreviews")

// MARK: - Row

/// Which preview sits in which slot. App Store Connect only keeps an order, so after a sync stops
/// halfway the remaining previews move up; this remembers where they belong until a sync finishes.
struct PreviewSlotMap {
    var ids: [Int: String] = [:]
    /// Slots whose folder file already reached App Store Connect.
    var uploaded: Set<Int> = []
}

@Observable
final class PreviewLocaleRow: Identifiable {
    let id: String  // locale code
    let locale: String
    let versionLocalizationID: String
    var existing: [PreviewDisplayType: [AppPreviewResource]] = [:]
    var existingSetIDs: [PreviewDisplayType: String] = [:]
    var incoming: [PreviewDisplayType: [LocalPreview]] = [:]
    /// Reuses the screenshot statuses: `.readyMerge` here means "ASC already has previews that matching
    /// local slots will replace".
    var status: LocaleSyncStatus = .idle
    /// Slot maps of an unfinished sync, per device.
    var interrupted: [PreviewDisplayType: PreviewSlotMap] = [:]

    init(locale: String, versionLocalizationID: String) {
        self.id = locale
        self.locale = locale
        self.versionLocalizationID = versionLocalizationID
    }

    var hasAnyExisting: Bool { existing.values.contains { !$0.isEmpty } }
    var hasAnyIncoming: Bool { incoming.values.contains { !$0.isEmpty } }

    /// Existing previews a sync would delete: those sitting in a slot the folder also provides.
    var replacedCount: Int {
        incoming.reduce(0) { sum, entry in
            let map = slotMap(for: entry.key)
            return sum + entry.value.filter { map.ids[$0.slot] != nil && !map.uploaded.contains($0.slot) }.count
        }
    }

    func slotMap(for device: PreviewDisplayType) -> PreviewSlotMap {
        if let map = interrupted[device] { return map }
        let ids = (existing[device] ?? []).enumerated().map { ($0.offset + 1, $0.element.id) }
        return PreviewSlotMap(ids: Dictionary(uniqueKeysWithValues: ids))
    }

    /// Matches the remembered slots to what App Store Connect has now: previews that are gone leave
    /// their slot, unknown ones (an upload whose answer never arrived) take the first free one.
    func reconcileInterruptedSlots() {
        for (device, remembered) in interrupted {
            var map = remembered
            let current = (existing[device] ?? []).map(\.id)
            map.ids = map.ids.filter { current.contains($0.value) }
            map.uploaded.formIntersection(map.ids.keys)
            for id in current where !map.ids.values.contains(id) {
                var slot = 1
                while map.ids[slot] != nil { slot += 1 }
                map.ids[slot] = id
            }
            interrupted[device] = map
        }
    }

    var problemPreviews: [(device: PreviewDisplayType, slot: Int, preview: AppPreviewResource)] {
        collect { $0.isProblem }
    }
    var hasProblems: Bool { !problemPreviews.isEmpty }

    var pendingPreviews: [(device: PreviewDisplayType, slot: Int, preview: AppPreviewResource)] {
        collect { $0.isPendingDelivery }
    }
    var hasPendingDelivery: Bool { !pendingPreviews.isEmpty }

    var incomingWarnings: [String] {
        incoming.values.flatMap { $0 }.flatMap { file in
            file.validationWarnings.map { "\(file.fileName): \($0)" }
        }
    }

    var isFailedUpload: Bool {
        if case .failed = status { return true }
        return false
    }

    private func collect(_ predicate: (AppPreviewResource) -> Bool) -> [(device: PreviewDisplayType, slot: Int, preview: AppPreviewResource)] {
        var out: [(PreviewDisplayType, Int, AppPreviewResource)] = []
        for device in PreviewDisplayType.allCases {
            for (index, preview) in (existing[device] ?? []).enumerated() where predicate(preview) {
                out.append((device, index + 1, preview))
            }
        }
        return out
    }
}

// MARK: - ViewModel

@Observable
@MainActor
final class AppPreviewsViewModel {
    var rows: [PreviewLocaleRow] = []
    var folderURL: URL?
    var folderPathDisplay: String = ""
    var isLoading = false
    var isScanning = false
    var isSyncing = false
    var errorMessage: String?
    var successMessage: String?

    private let api: AppStoreConnectAPI
    let platform: AppPlatform

    var displayTypes: [PreviewDisplayType] { PreviewDisplayType.all(for: platform) }

    /// Videos are 10–500 MB each, so keep parallelism low: bandwidth, not API latency, is the bottleneck.
    private let maxConcurrentLocales = 2

    init(credentials: ProfileCredentials, platform: AppPlatform) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.platform = platform
    }

    // MARK: - Bounded Parallel

    private func runBounded<T: Sendable>(
        _ items: [PreviewLocaleRow],
        limit: Int,
        op: @MainActor @escaping (PreviewLocaleRow) async -> T
    ) async -> [T] {
        guard !items.isEmpty else { return [] }
        var results: [T] = []
        results.reserveCapacity(items.count)
        await withTaskGroup(of: T.self) { group in
            var index = 0
            while index < min(limit, items.count) {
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

    func seed(versionLocalizations: [(locale: String, id: String)]) {
        rows = versionLocalizations
            .sorted { $0.locale < $1.locale }
            .map { PreviewLocaleRow(locale: $0.locale, versionLocalizationID: $0.id) }
        if folderURL != nil {
            Task { await scanFolder() }
        }
    }

    func loadExistingPreviews() async {
        guard !rows.isEmpty else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        await withTaskGroup(of: (String, Result<(sets: [AppPreviewSetResource], previews: [AppPreviewResource]), Error>).self) { group in
            for row in rows {
                let locID = row.versionLocalizationID
                group.addTask { [api] in
                    do {
                        return (locID, .success(try await api.fetchPreviewSets(versionLocalizationID: locID)))
                    } catch {
                        return (locID, .failure(error))
                    }
                }
            }
            for await (locID, result) in group {
                // By localization, not locale: the version may have been switched while this was loading.
                guard let row = rows.first(where: { $0.versionLocalizationID == locID }) else { continue }
                switch result {
                case .success(let (sets, previews)):
                    applyFetchedSets(to: row, sets: sets, previews: previews)
                    if case .failed = row.status { row.status = .idle }
                case .failure(let error):
                    row.status = .failed(error.localizedDescription)
                }
            }
        }
        recomputeReadiness()
    }

    private func refresh(row: PreviewLocaleRow) async {
        do {
            let (sets, previews) = try await api.fetchPreviewSets(versionLocalizationID: row.versionLocalizationID)
            applyFetchedSets(to: row, sets: sets, previews: previews)
        } catch {
            logger.warning("Refresh failed for \(row.locale): \(error.localizedDescription)")
        }
    }

    private func applyFetchedSets(to row: PreviewLocaleRow, sets: [AppPreviewSetResource], previews: [AppPreviewResource]) {
        row.existing = [:]
        row.existingSetIDs = [:]
        let previewsByID = Dictionary(uniqueKeysWithValues: previews.map { ($0.id, $0) })
        for set in sets {
            guard let raw = set.attributes.previewType,
                  let device = PreviewDisplayType(rawValue: raw) else { continue }
            row.existingSetIDs[device] = set.id
            row.existing[device] = (set.relationships?.appPreviews?.data ?? []).compactMap { previewsByID[$0.id] }
        }
        row.reconcileInterruptedSlots()
    }

    // MARK: - Folder Scan

    func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose Folder"
        panel.title = "Select app previews folder"
        if panel.runModal() == .OK, let url = panel.url {
            applyFolder(url)
        }
    }

    func applyFolder(_ url: URL) {
        folderURL = url
        folderPathDisplay = url.path
        errorMessage = nil
        successMessage = nil
        Task { await scanFolder() }
    }

    private func scanFolder() async {
        guard let url = folderURL else { return }
        isScanning = true
        defer { isScanning = false }
        do {
            let (scanned, skipped) = try await PreviewScanner.scan(rootFolder: url, knownASCLocales: Set(rows.map(\.locale)), platform: platform)
            for row in rows {
                row.incoming = Dictionary(grouping: scanned[row.locale] ?? [], by: \.device)
                    .mapValues { $0.sorted { $0.slot < $1.slot } }
                // The files may have changed, so nothing counts as already uploaded any more.
                for device in Array(row.interrupted.keys) { row.interrupted[device]?.uploaded = [] }
            }
            recomputeReadiness()
            let matched = rows.filter(\.hasAnyIncoming).count
            let warned = rows.filter { !$0.incomingWarnings.isEmpty }.count
            successMessage = "Matched \(matched) locale\(matched == 1 ? "" : "s") from folder."
                + (warned > 0 ? " \(warned) with spec warnings." : "")
                + (skipped.isEmpty ? "" : " Skipped because the slot already had a file: \(skipped.prefix(3).joined(separator: ", "))\(skipped.count > 3 ? " and \(skipped.count - 3) more" : "").")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func recomputeReadiness() {
        for row in rows {
            switch row.status {
            case .failed, .uploading, .processing: continue
            default: break
            }
            if !row.hasAnyIncoming {
                row.status = .noLocal
            } else if row.replacedCount > 0 {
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

    private func sortPriority(for row: PreviewLocaleRow) -> Int {
        if row.isFailedUpload || row.hasProblems { return 0 }
        if row.hasPendingDelivery { return 1 }
        switch row.status {
        case .readyMerge: return 2
        case .uploading, .processing: return 3
        case .stillProcessing: return 1
        case .readyDirect: return 4
        case .failed: return 0
        case .completed: return 5
        case .idle, .noLocal: return 6
        }
    }

    // MARK: - Summary

    var readyDirectCount: Int { rows.filter { $0.status == .readyDirect }.count }
    var readyReplaceCount: Int { rows.filter { $0.status == .readyMerge }.count }
    var retryableCount: Int { rows.filter { $0.isFailedUpload && $0.hasAnyIncoming }.count }
    var replacedPreviewTotal: Int { rows.filter { $0.status == .readyMerge }.reduce(0) { $0 + $1.replacedCount } }
    var totalExistingCount: Int { rows.reduce(0) { $0 + $1.existing.values.reduce(0) { $0 + $1.count } } }
    var localesWithExistingCount: Int { rows.filter(\.hasAnyExisting).count }

    var pendingDeliveryCount: Int { rows.reduce(0) { $0 + $1.pendingPreviews.count } }

    // MARK: - Sync

    /// Upload every ready locale. With `replaceExisting` false, locales where the folder would overwrite
    /// an existing ASC preview are skipped; failed rows are always retried.
    func syncAll(replaceExisting: Bool) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }

        let targets = rows.filter { row in
            guard row.hasAnyIncoming else { return false }
            if row.isFailedUpload { return replaceExisting || row.replacedCount == 0 }
            return row.status == .readyDirect || (replaceExisting && row.status == .readyMerge)
        }
        guard !targets.isEmpty else {
            successMessage = "Nothing to sync."
            return
        }

        let results = await runBounded(targets, limit: maxConcurrentLocales) { [weak self] row -> Bool in
            guard let self else { return false }
            return await self.syncRow(row)
        }
        let ok = results.filter { $0 }.count
        let failed = results.count - ok
        if failed == 0 {
            successMessage = "Uploaded previews for \(ok) locale\(ok == 1 ? "" : "s")."
                + (pendingDeliveryCount > 0 ? " Apple is still transcoding \(pendingDeliveryCount) — refresh later." : "")
        } else {
            errorMessage = "Uploaded \(ok), failed \(failed). See per-locale errors."
        }
    }

    func syncLocale(_ row: PreviewLocaleRow) async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }
        if await syncRow(row) {
            successMessage = "Uploaded previews for \(row.locale)."
        }
    }

    /// Upload every local file for `row`, replacing the ASC preview in the same slot and keeping the rest.
    /// After a failure the slot map stays on the row, so a retry continues where this run stopped.
    private func syncRow(_ row: PreviewLocaleRow) async -> Bool {
        let total = row.incoming.values.reduce(0) { $0 + $1.count }
        var done = 0
        row.status = .uploading(current: 0, total: total)

        do {
            for device in row.incoming.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                let files = row.incoming[device] ?? []
                guard !files.isEmpty else { continue }

                let setID: String
                if let existingSet = row.existingSetIDs[device] {
                    setID = existingSet
                } else {
                    setID = try await api.createPreviewSet(versionLocalizationID: row.versionLocalizationID, previewType: device.rawValue).id
                    row.existingSetIDs[device] = setID
                }

                row.interrupted[device] = row.slotMap(for: device)
                for file in files {
                    if row.interrupted[device]?.uploaded.contains(file.slot) != true {
                        // Delete first: a set holds at most three previews, so uploading before deleting
                        // could overflow. One slot at a time, so a failure costs one preview at most.
                        if let oldID = row.interrupted[device]?.ids[file.slot] {
                            try await api.deletePreview(previewID: oldID)
                            row.interrupted[device]?.ids[file.slot] = nil
                        }
                        try await uploadSingle(file: file, setID: setID) { reservedID in
                            row.interrupted[device]?.ids[file.slot] = reservedID
                        }
                        row.interrupted[device]?.uploaded.insert(file.slot)
                    }
                    done += 1
                    row.status = .uploading(current: done, total: total)
                }

                // Slot order: the new upload where the folder had one, otherwise the kept ASC preview.
                let orderedIDs = (row.interrupted[device]?.ids ?? [:]).sorted { $0.key < $1.key }.map(\.value)
                if orderedIDs.count > 1 {
                    try? await api.reorderPreviews(previewSetID: setID, orderedIDs: orderedIDs)
                }
            }
        } catch {
            row.status = .failed(error.localizedDescription)
            await refresh(row: row)
            return false
        }

        let uploadedIDs = row.interrupted.values.flatMap { map in map.uploaded.compactMap { map.ids[$0] } }
        let failed = await awaitUpload(for: row, previewIDs: uploadedIDs)
        if failed.isEmpty {
            row.interrupted = [:]
        } else {
            // A retry sends only the rejected files again, each into its own slot.
            for (device, map) in row.interrupted {
                row.interrupted[device]?.uploaded = map.uploaded.filter { slot in map.ids[slot].map { !failed.contains($0) } ?? false }
            }
        }
        await refresh(row: row)
        if failed.isEmpty {
            row.status = .completed(count: total)
            return true
        }
        row.status = .failed("\(failed.count) preview\(failed.count == 1 ? "" : "s") rejected by App Store Connect")
        return false
    }

    /// `onReserve` gets the new preview's ID before the bytes go up: from then on it takes a place in
    /// the set, even if the upload fails.
    private func uploadSingle(file: LocalPreview, setID: String, onReserve: (String) -> Void) async throws {
        let data = try Data(contentsOf: file.fileURL, options: .mappedIfSafe)
        let reservation = try await api.createPreviewReservation(
            previewSetID: setID,
            fileName: file.fileName,
            fileSize: data.count,
            mimeType: file.mimeType
        )
        onReserve(reservation.id)
        try await api.uploadAssetChunks(operations: reservation.attributes.uploadOperations ?? [], fileData: data)
        try await api.commitPreview(previewID: reservation.id, sourceChecksum: ChecksumHelper.md5Hex(of: data))
        logger.info("Uploaded \(file.fileName) for preview set \(setID)")
    }

    /// Poll until each preview's bytes are accepted (asset state COMPLETE) or rejected. Transcoding
    /// (`videoDeliveryState`) can take much longer; we don't block on it — the pending badge tracks it.
    /// Returns IDs that Apple rejected or purged. Previews still in flight at the deadline are not failures.
    private func awaitUpload(for row: PreviewLocaleRow, previewIDs: [String], maxSeconds: Double = 300) async -> Set<String> {
        guard !previewIDs.isEmpty else { return [] }
        var pending = Set(previewIDs)
        var failed: Set<String> = []
        let deadline = Date().addingTimeInterval(maxSeconds)
        row.status = .processing(remaining: pending.count)

        while !pending.isEmpty, Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            do {
                let (_, previews) = try await api.fetchPreviewSets(versionLocalizationID: row.versionLocalizationID)
                let byID = Dictionary(uniqueKeysWithValues: previews.map { ($0.id, $0) })
                for id in Array(pending) {
                    guard let preview = byID[id] else {
                        pending.remove(id)
                        failed.insert(id)
                        continue
                    }
                    if preview.isProblem {
                        pending.remove(id)
                        failed.insert(id)
                    } else if (preview.attributes.assetDeliveryState?.state ?? "").uppercased() == "COMPLETE" {
                        pending.remove(id)
                    }
                }
                row.status = .processing(remaining: pending.count)
            } catch {
                logger.warning("Poll failed for \(row.locale): \(error.localizedDescription)")
            }
        }
        return failed
    }

    // MARK: - Delete All

    /// Delete every preview set on every locale for this version. Destructive — caller confirms first.
    func deleteAllPreviews() async {
        guard !isSyncing else { return }
        isSyncing = true
        errorMessage = nil
        successMessage = nil
        defer {
            isSyncing = false
            sortRows()
        }

        let targets = rows.filter { $0.hasAnyExisting || !$0.existingSetIDs.isEmpty }
        guard !targets.isEmpty else {
            successMessage = "No previews to delete."
            return
        }

        let results = await runBounded(targets, limit: maxConcurrentLocales) { [weak self] row -> (deleted: Int, failed: Int) in
            guard let self else { return (0, 0) }
            var deleted = 0
            var failed = 0
            for (device, setID) in row.existingSetIDs {
                let count = row.existing[device]?.count ?? 0
                do {
                    try await self.api.deletePreviewSet(previewSetID: setID)
                    deleted += count
                } catch {
                    failed += count
                    logger.error("Delete preview set failed for \(row.locale) set \(setID): \(error.localizedDescription)")
                }
            }
            row.status = .idle
            row.interrupted = [:]
            return (deleted, failed)
        }

        await loadExistingPreviews()

        let totalDeleted = results.reduce(0) { $0 + $1.deleted }
        let totalFailed = results.reduce(0) { $0 + $1.failed }
        if totalFailed == 0 {
            successMessage = "Deleted \(totalDeleted) preview\(totalDeleted == 1 ? "" : "s")."
        } else {
            errorMessage = "Deleted \(totalDeleted), \(totalFailed) failed. See logs."
        }
    }
}
