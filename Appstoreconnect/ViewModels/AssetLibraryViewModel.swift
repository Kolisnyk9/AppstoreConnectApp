import Foundation

enum AssetSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newest, oldest, name
    var id: String { rawValue }
    var label: String {
        switch self {
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        case .name: return "Name"
        }
    }
}

enum AssetLayout: String, Sendable {
    case grid, list
}

@Observable
final class AssetLibraryViewModel {
    private let api: AppStoreConnectAPI
    private let appID: String

    var isLoading = false
    var errorMessage: String?
    /// Set when the app has no library (Apple hasn't enabled it, or the key lacks access).
    var unavailableReason: String?
    var hasLoaded = false

    private(set) var assets: [LibraryAsset] = []
    private(set) var libraryID: String?
    /// Videos are fetched separately and may fail on their own; surfaced as a soft warning.
    private(set) var videosWarning: String?

    // Filters
    /// nil = every usage.
    var usageFilter: AssetUsage? {
        didSet { if usageFilter != oldValue { deviceFilter = [] } }
    }
    /// Device sizes ticked for the selected screenshot/preview usage; empty = all sizes.
    var deviceFilter: Set<AssetDeviceClass> = []
    var statusFilter: AssetStatus?
    var searchText = ""
    var sortOrder: AssetSortOrder = .newest
    var layout: AssetLayout = .grid

    // Inspector
    var selectedAssetID: String?
    private(set) var placements: [String: [LooseResource]] = [:]
    private(set) var loadingPlacementsFor: String?
    private(set) var placementErrors: [String: String] = [:]

    // Multi-select & delete
    var isSelecting = false {
        didSet { if !isSelecting { checkedIDs = [] } }
    }
    var checkedIDs: Set<String> = []
    private(set) var isDeleting = false
    private(set) var deleteProgress: (done: Int, total: Int) = (0, 0)
    /// Per-asset failures from the last delete, shown as a soft warning.
    private(set) var deleteFailures: [String] = []
    /// Assets the last delete left alone because Apple keeps anything sent to App Review.
    private(set) var keptSubmittedCount = 0

    // Specs
    private(set) var specs: [AssetSpec] = []
    private(set) var isLoadingSpecs = false
    private(set) var specsError: String?

    init(credentials: ProfileCredentials, appID: String) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
    }

    // MARK: - Derived

    var selectedAsset: LibraryAsset? {
        guard let selectedAssetID else { return nil }
        return assets.first { $0.id == selectedAssetID }
    }

    /// Usage + device + search scope, before the status filter — drives the status counts.
    private var baseFiltered: [LibraryAsset] {
        var result = assets
        if let usageFilter { result = result.filter { $0.usage == usageFilter } }
        if !deviceFilter.isEmpty { result = result.filter { $0.deviceClass.map(deviceFilter.contains) ?? false } }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(query)
                    || ($0.placementType?.localizedCaseInsensitiveContains(query) ?? false)
                    || ($0.dimensionsText?.contains(query) ?? false)
                    || ($0.deviceClass?.label.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        return result
    }

    var filteredAssets: [LibraryAsset] {
        var result = baseFiltered
        if let statusFilter { result = result.filter { $0.status == statusFilter } }
        switch sortOrder {
        case .newest: return result.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        case .oldest: return result.sorted { ($0.createdDate ?? .distantPast) < ($1.createdDate ?? .distantPast) }
        case .name: return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    func count(usage: AssetUsage?) -> Int {
        guard let usage else { return assets.count }
        return assets.lazy.filter { $0.usage == usage }.count
    }

    func count(device: AssetDeviceClass, usage: AssetUsage) -> Int {
        assets.lazy.filter { $0.usage == usage && $0.deviceClass == device }.count
    }

    /// Usages that occur in this library, in App Store Connect's order.
    var presentUsages: [AssetUsage] {
        AssetUsage.allCases.filter { usage in assets.contains { $0.usage == usage } }
    }

    /// Device sizes that occur for a usage, grouped iPhone → iPad → other in size order.
    func presentDevices(for usage: AssetUsage) -> [AssetDeviceClass] {
        AssetDeviceClass.allCases.filter { device in assets.contains { $0.usage == usage && $0.deviceClass == device } }
    }

    func toggleDevice(_ device: AssetDeviceClass, in usage: AssetUsage) {
        if usageFilter != usage { usageFilter = usage }
        if deviceFilter.contains(device) { deviceFilter.remove(device) } else { deviceFilter.insert(device) }
    }

    func count(status: AssetStatus) -> Int {
        baseFiltered.lazy.filter { $0.status == status }.count
    }

    /// Statuses that actually occur, so the filter bar doesn't offer empty buckets.
    var presentStatuses: [AssetStatus] {
        AssetStatus.allCases.filter { status in assets.contains { $0.status == status } }
    }

    var hasActiveFilters: Bool {
        usageFilter != nil || !deviceFilter.isEmpty || statusFilter != nil || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func clearFilters() {
        usageFilter = nil
        deviceFilter = []
        statusFilter = nil
        searchText = ""
    }

    // MARK: - Selection

    var checkedAssets: [LibraryAsset] {
        assets.filter { checkedIDs.contains($0.id) }
    }

    /// Shown assets that can be deleted; submitted ones can't be checked.
    var deletableShown: [LibraryAsset] { filteredAssets.filter(\.canDelete) }

    var allShownChecked: Bool {
        let shown = deletableShown
        return !shown.isEmpty && shown.allSatisfy { checkedIDs.contains($0.id) }
    }

    func toggleChecked(_ asset: LibraryAsset) {
        guard asset.canDelete else { return }
        if checkedIDs.contains(asset.id) { checkedIDs.remove(asset.id) } else { checkedIDs.insert(asset.id) }
    }

    /// Checks every deletable asset the current filters show, or unchecks them if all are already checked.
    func toggleCheckAllShown() {
        let shownIDs = Set(deletableShown.map(\.id))
        if allShownChecked { checkedIDs.subtract(shownIDs) } else { checkedIDs.formUnion(shownIDs) }
    }

    func dismissDeleteFailures() {
        deleteFailures = []
        keptSubmittedCount = 0
    }

    // MARK: - Deleting

    /// Deletes assets one by one, keeping going past failures so one stuck asset doesn't block the rest.
    func delete(_ targets: [LibraryAsset]) async {
        guard !targets.isEmpty, !isDeleting else { return }
        isDeleting = true
        deleteFailures = []
        // Submitted assets aren't sent at all: Apple would refuse each one.
        let deletable = targets.filter(\.canDelete)
        keptSubmittedCount = targets.count - deletable.count
        checkedIDs.subtract(targets.filter { !$0.canDelete }.map(\.id))
        deleteProgress = (0, deletable.count)
        defer { isDeleting = false }

        var deleted: Set<String> = []
        for asset in deletable {
            do {
                try await api.deleteAssetLibraryMedia(kind: asset.kind, id: asset.id)
                deleted.insert(asset.id)
            } catch where Self.isPreviouslySubmitted(error) {
                // The listed state was out of date; Apple keeps it, which isn't an error to fix.
                keptSubmittedCount += 1
                checkedIDs.remove(asset.id)
            } catch {
                deleteFailures.append("\(asset.name): \(Self.describe(error))")
            }
            deleteProgress.done += 1
        }

        assets.removeAll { deleted.contains($0.id) }
        checkedIDs.subtract(deleted)
        for id in deleted {
            placements[id] = nil
            placementErrors[id] = nil
        }
        if let selectedAssetID, deleted.contains(selectedAssetID) { self.selectedAssetID = nil }
        if checkedIDs.isEmpty && deleteFailures.isEmpty { isSelecting = false }
    }

    // MARK: - Loading

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load()
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        unavailableReason = nil
        videosWarning = nil
        defer { isLoading = false }

        do {
            guard let library = try await api.fetchAssetLibrary(appID: appID) else {
                unavailableReason = "This app doesn't have an Asset Library yet."
                hasLoaded = true
                return
            }
            libraryID = library.id

            async let imagesTask = api.fetchAssetLibraryMedia(libraryID: library.id, kind: .image)
            async let videosResult: Result<[LooseResource], Error> = {
                do { return .success(try await api.fetchAssetLibraryMedia(libraryID: library.id, kind: .video)) }
                catch { return .failure(error) }
            }()

            let images = try await imagesTask
            var loaded = images.map { LibraryAsset(resource: $0, kind: .image) }
            switch await videosResult {
            case .success(let videos): loaded += videos.map { LibraryAsset(resource: $0, kind: .video) }
            case .failure(let error): videosWarning = "Videos couldn't be loaded: \(Self.describe(error))"
            }

            if Task.isCancelled { return }
            assets = loaded
            checkedIDs.formIntersection(loaded.map(\.id))
            if let selectedAssetID, !loaded.contains(where: { $0.id == selectedAssetID }) {
                self.selectedAssetID = nil
            }
            hasLoaded = true
        } catch {
            if Task.isCancelled { return }
            if case let APIError.httpError(status, _) = error, status == 403 || status == 404 {
                unavailableReason = status == 403
                    ? "This API key can't read the Asset Library. It needs the Admin, App Manager or Marketing role."
                    : "Apple hasn't enabled the Asset Library for this app yet."
                hasLoaded = true
            } else {
                errorMessage = Self.describe(error)
            }
        }
    }

    func loadPlacementsIfNeeded(for asset: LibraryAsset) async {
        guard placements[asset.id] == nil, loadingPlacementsFor != asset.id else { return }
        loadingPlacementsFor = asset.id
        defer { if loadingPlacementsFor == asset.id { loadingPlacementsFor = nil } }
        do {
            placements[asset.id] = try await api.fetchAssetPlacements(assetID: asset.id, kind: asset.kind)
        } catch {
            placementErrors[asset.id] = Self.describe(error)
        }
    }

    func loadSpecsIfNeeded() async {
        guard specs.isEmpty, !isLoadingSpecs else { return }
        isLoadingSpecs = true
        specsError = nil
        defer { isLoadingSpecs = false }
        do {
            let resources = try await api.fetchAssetLibrarySpecs()
            specs = resources.flatMap(Self.parseSpecs)
        } catch {
            specsError = Self.describe(error)
        }
    }

    // MARK: - Parsing

    private static func parseSpecs(_ resource: LooseResource) -> [AssetSpec] {
        var result: [AssetSpec] = []
        for kind in AssetMediaKind.allCases {
            let entries = resource.attributes?["\(kind.rawValue)Specs"]?.array ?? []
            for (index, entry) in entries.enumerated() {
                let dims = entry["dimensions"]
                let dimensionText: String
                if let minW = dims?["minWidth"]?.int, let minH = dims?["minHeight"]?.int {
                    let maxW = dims?["maxWidth"]?.int ?? minW
                    let maxH = dims?["maxHeight"]?.int ?? minH
                    dimensionText = (minW == maxW && minH == maxH)
                        ? "\(minW) × \(minH)"
                        : "\(minW)–\(maxW) × \(minH)–\(maxH)"
                } else {
                    dimensionText = dims?.displayText ?? "—"
                }
                let ratio = entry["aspectRatio"]
                let ratioText: String
                if let w = ratio?["width"]?.string, let h = ratio?["height"]?.string {
                    ratioText = "\(w):\(h)"
                } else {
                    ratioText = ratio?.displayText ?? "—"
                }
                result.append(AssetSpec(
                    id: entry["specId"]?.string ?? "\(kind.rawValue)-\(index)",
                    kind: kind,
                    aspectRatio: ratioText,
                    dimensions: dimensionText,
                    placements: entry["compatiblePlacementTypes"]?.array?.compactMap(\.string) ?? []
                ))
            }
        }
        return result
    }

    /// 409 STATE_ERROR.ASSET_PREVIOUSLY_SUBMITTED_FOR_REVIEW: the asset went to App Review once and can't be deleted.
    static func isPreviouslySubmitted(_ error: Error) -> Bool {
        guard case let APIError.httpError(status, body) = error, status == 409,
              let data = body.data(using: .utf8),
              let parsed = try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: data) else { return false }
        return parsed.errors.contains { $0.code == "STATE_ERROR.ASSET_PREVIOUSLY_SUBMITTED_FOR_REVIEW" }
    }

    private static func describe(_ error: Error) -> String {
        if case let APIError.httpError(status, body) = error {
            if let data = body.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: data),
               let first = parsed.errors.first {
                return "HTTP \(status): \(first.detail ?? first.title ?? "Unknown error")"
            }
            return "HTTP \(status)"
        }
        return error.localizedDescription
    }
}
