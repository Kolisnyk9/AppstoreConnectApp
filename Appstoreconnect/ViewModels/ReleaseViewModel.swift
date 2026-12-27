import Foundation

/// Takes one app's next version from "text is ready" to live: build, pre-check, submission, release.
@Observable
final class ReleaseViewModel {
    private let api: AppStoreConnectAPI
    private let appID: String

    private(set) var platform: AppPlatform = .ios
    /// The platform the editor shows; used when the app has versions on it.
    var preferredPlatform: AppPlatform?
    /// The version on its way to the App Store, if there is one.
    private(set) var version: AppStoreVersionResource?
    /// The version customers get today.
    private(set) var liveVersion: AppStoreVersionResource?
    private(set) var isUpdate = false

    private(set) var builds: [ReleaseBuild] = []
    private(set) var attachedBuild: ReleaseBuild?
    private(set) var phasedRelease: LooseResource?
    private(set) var livePhasedRelease: LooseResource?
    /// The open submission carrying `version`.
    private(set) var submissionID: String?
    private(set) var submissionState: String?

    private(set) var issues: [ReadinessIssue]?
    private(set) var checkedAt: Date?
    private(set) var isChecking = false

    private(set) var hasLoaded = false
    private(set) var isLoading = false
    /// Describes the change being sent to Apple; every control is off meanwhile.
    private(set) var workingLabel: String?
    var errors: [String] = []
    var message: String?

    init(credentials: ProfileCredentials, appID: String) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
    }

    // MARK: - Derived state

    var state: String { version?.attributes.appVersionState ?? "" }
    var isBusy: Bool { isLoading || isChecking || workingLabel != nil }
    var canEdit: Bool { VersionState.editable.contains(state) }
    var canSubmit: Bool { VersionState.submittable.contains(state) }
    var isRejected: Bool { VersionState.rejected.contains(state) }
    var isWaitingForRelease: Bool { state == "PENDING_DEVELOPER_RELEASE" }
    var canCancelReview: Bool { VersionState.inReview.contains(state) && submissionID != nil }
    var blockers: [ReadinessIssue] { issues?.filter { $0.severity == .blocker } ?? [] }
    var warnings: [ReadinessIssue] { issues?.filter { $0.severity == .warning } ?? [] }
    var releaseType: String { version?.attributes.releaseType ?? "AFTER_APPROVAL" }
    var scheduledDate: Date? { version?.attributes.earliestReleaseDate.flatMap(ReleaseDate.parse) }
    var livePhasedState: String? { livePhasedRelease?.attr("phasedReleaseState")?.string }

    // MARK: - Loading

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errors = []
        do {
            try await refresh()
            hasLoaded = true
        } catch {
            errors = APIErrorMessages.from(error)
        }
        isLoading = false
    }

    private func refresh() async throws {
        let all = try await api.fetchVersions(appID: appID, platform: nil)
        let platform = AppPlatform.resolve(from: all, preferring: preferredPlatform)
        let versions = all.filter { $0.attributes.platform == platform.rawValue }
        let current = versions.first { LocalizationEditorViewModel.inFlightStates.contains($0.attributes.appVersionState ?? "") }
        let live = versions
            .filter { $0.attributes.appVersionState == "READY_FOR_DISTRIBUTION" }
            .max { ($0.attributes.createdDate ?? "") < ($1.attributes.createdDate ?? "") }

        async let livePhased = phased(live)
        async let currentPhased = phased(current)
        var builds: [ReleaseBuild] = []
        var attached: ReleaseBuild?
        var submission: LooseResource?
        if let current {
            async let buildsTask = api.fetchBuilds(appID: appID, platform: platform, versionString: current.attributes.versionString)
            async let attachedTask = api.fetchAttachedBuild(versionID: current.id)
            async let submissionsTask = api.fetchOpenReviewSubmissions(appID: appID, platform: platform)
            let submissions: [LooseResource]
            (builds, attached, submissions) = try await (buildsTask, attachedTask, submissionsTask)
            submission = submissions.first { $0.relationshipID("appStoreVersionForReview") == current.id }
        }
        let (phasedNow, phasedLive) = try await (currentPhased, livePhased)

        self.platform = platform
        // What was checked may no longer be what's there.
        if current?.id != version?.id || attached != attachedBuild { issues = nil }
        version = current
        liveVersion = live
        isUpdate = versions.contains { VersionState.published.contains($0.attributes.appVersionState ?? "") }
        self.builds = builds
        attachedBuild = attached
        submissionID = submission?.id
        submissionState = submission?.attr("state")?.string
        phasedRelease = phasedNow
        livePhasedRelease = phasedLive
    }

    private func phased(_ version: AppStoreVersionResource?) async throws -> LooseResource? {
        guard let version else { return nil }
        return try await api.fetchPhasedRelease(versionID: version.id)
    }

    /// Runs one change, then re-reads everything so the screen shows Apple's view, not an assumption.
    private func perform(_ label: String, success: String?, _ change: () async throws -> Void) async -> Bool {
        guard workingLabel == nil else { return false }
        workingLabel = label
        defer { workingLabel = nil }
        errors = []
        message = nil
        var succeeded = true
        do {
            try await change()
            message = success
        } catch {
            errors = Self.describe(error)
            succeeded = false
        }
        do {
            try await refresh()
        } catch {
            errors += ["Couldn't refresh the status: \(error.localizedDescription) Reload before doing anything else."]
        }
        return succeeded
    }

    private static func describe(_ error: Error) -> [String] {
        if let error = error as? ReleaseError { return [error.localizedDescription] }
        guard error is URLError else { return APIErrorMessages.from(error) }
        return ["\(error.localizedDescription) The request may still have reached Apple. Check the status here before trying again."]
    }

    // MARK: - Version setup

    func attach(_ build: ReleaseBuild) async {
        guard let version, build.isSelectable else { return }
        _ = await perform("Attaching build \(build.number)…", success: "Build \(build.number) attached.") {
            try await api.attachBuild(versionID: version.id, buildID: build.id)
        }
        issues = nil
    }

    func answerEncryption(for build: ReleaseBuild, usesNonExempt: Bool) async {
        _ = await perform("Saving export compliance…", success: "Export compliance saved for build \(build.number).") {
            try await api.setExportCompliance(buildID: build.id, usesNonExemptEncryption: usesNonExempt)
        }
        issues = nil
    }

    func setReleaseType(_ type: String, date: Date?) async {
        guard let version else { return }
        var attributes: [String: JSONValue] = ["releaseType": .string(type), "earliestReleaseDate": .null]
        if type == "SCHEDULED", let date {
            attributes["earliestReleaseDate"] = .string(ISO8601DateFormatter().string(from: date))
        }
        _ = await perform("Saving release option…", success: "Release option saved.") {
            try await api.patchVersion(versionID: version.id, attributes: attributes)
        }
    }

    func setPhased(_ enabled: Bool) async {
        guard let version else { return }
        _ = await perform("Saving phased release…", success: enabled ? "Phased release is on." : "Phased release is off.") {
            if enabled {
                try await api.createPhasedRelease(versionID: version.id)
            } else if let id = phasedRelease?.id {
                try await api.deletePhasedRelease(id: id)
            }
        }
    }

    // MARK: - Pre-check

    /// Reads what's saved in App Store Connect, since that's what Apple reviews.
    func runCheck() async {
        guard let version, !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        errors = []
        do {
            let snapshot = try await makeSnapshot(for: version)
            issues = ReleaseCheck.issues(for: snapshot)
            checkedAt = Date()
        } catch {
            issues = nil
            errors = APIErrorMessages.from(error)
        }
    }

    private func makeSnapshot(for version: AppStoreVersionResource) async throws -> ReleaseSnapshot {
        async let versionsTask = api.fetchVersions(appID: appID, platform: platform)
        async let locsTask = api.fetchLocalizations(versionID: version.id)
        async let appInfosTask = api.fetchAppInfos(appID: appID)
        async let primaryTask = api.fetchPrimaryLocale(appID: appID)
        async let rightsTask = api.fetchContentRights(appID: appID)
        async let detailTask = api.fetchReviewDetail(versionID: version.id)
        async let buildTask = api.fetchAttachedBuild(versionID: version.id)

        let (versions, locs, appInfos) = try await (versionsTask, locsTask, appInfosTask)
        var infoLocs: [AppInfoLocalizationResource] = []
        var hasCategory = false
        if let appInfo = LocalizationEditorViewModel.editableAppInfo(in: appInfos) {
            async let infoTask = api.fetchAppInfoLocalizations(appInfoID: appInfo.id)
            async let categoryTask = api.hasPrimaryCategory(appInfoID: appInfo.id)
            (infoLocs, hasCategory) = try await (infoTask, categoryTask)
        }
        let (media, unreadable) = await loadMedia(for: locs)

        var snapshot = ReleaseSnapshot(
            platform: platform,
            primaryLocale: try await primaryTask,
            isUpdate: isUpdate,
            copyright: (versions.first { $0.id == version.id } ?? version).attributes.copyright,
            build: try await buildTask,
            versionLocalizations: locs,
            infoLocalizations: infoLocs,
            hasPrimaryCategory: hasCategory,
            contentRights: try await rightsTask,
            reviewDetail: try await detailTask,
            media: media,
            unreadableMedia: unreadable
        )
        snapshot.brokenLinks = await LinkChecker.broken(Array(ReleaseCheck.links(in: snapshot).keys))
        return snapshot
    }

    /// Two requests per language, a few languages at a time to stay clear of Apple's hourly quota.
    private func loadMedia(for locs: [AppStoreVersionLocalizationResource]) async -> ([String: LocaleMedia], [String]) {
        let api = api
        var media: [String: LocaleMedia] = [:]
        var unreadable: [String] = []
        await withTaskGroup(of: (String, LocaleMedia?).self) { group in
            var remaining = locs.makeIterator()
            func addNext() {
                guard let loc = remaining.next() else { return }
                group.addTask { (loc.attributes.locale, try? await Self.media(for: loc.id, api: api)) }
            }
            for _ in 0..<4 { addNext() }
            for await (locale, result) in group {
                if let result { media[locale] = result } else { unreadable.append(locale) }
                addNext()
            }
        }
        return (media, unreadable)
    }

    private static func media(for localizationID: String, api: AppStoreConnectAPI) async throws -> LocaleMedia {
        let (shotSets, shots) = try await api.fetchScreenshotSets(versionLocalizationID: localizationID)
        let (_, previews) = try await api.fetchPreviewSets(versionLocalizationID: localizationID)
        var media = LocaleMedia()
        for set in shotSets {
            guard let type = set.attributes.screenshotDisplayType else { continue }
            let count = set.relationships?.appScreenshots?.data?.count ?? 0
            media.screenshotCounts[type, default: 0] += count
            if ScreenshotDisplayType(rawValue: type)?.isLegacy == true { media.legacyScreenshots += count }
        }
        media.failedScreenshots = shots.count(where: \.isProblem)
        media.pendingScreenshots = shots.count(where: \.isPendingDelivery)
        media.failedPreviews = previews.count(where: \.isProblem)
        media.pendingPreviews = previews.count(where: \.isPendingDelivery)
        return media
    }

    // MARK: - Submission

    /// Sends the version to App Review.
    func submit() async -> Bool {
        guard let version, canSubmit else { return false }
        return await perform("Submitting to App Review…", success: "Version \(version.attributes.versionString) was sent to App Review.") {
            let open = try await api.fetchOpenReviewSubmissions(appID: appID, platform: platform)
            if open.contains(where: { $0.attr("state")?.string == "UNRESOLVED_ISSUES" }) {
                throw ReleaseError.unresolvedIssues
            }

            // Apple keeps an unsent submission around as a draft, so reuse it instead of adding another.
            let draftID: String
            var alreadyAdded = false
            if let draft = open.first(where: { $0.attr("state")?.string == "READY_FOR_REVIEW" }) {
                draftID = draft.id
                let items = try await api.fetchReviewSubmissionItems(submissionID: draft.id)
                    .filter { $0.attr("state")?.string != "REMOVED" }
                // Submitting sends everything in the draft, so never send things the user didn't pick here.
                guard items.allSatisfy({ $0.relationshipID("appStoreVersion") == version.id }) else {
                    throw ReleaseError.draftHasOtherItems
                }
                alreadyAdded = !items.isEmpty
            } else {
                draftID = try await api.createReviewSubmission(appID: appID, platform: platform)
            }

            let addedItemID = alreadyAdded ? nil : try await api.addVersionToSubmission(submissionID: draftID, versionID: version.id)
            do {
                try await api.submitReviewSubmission(id: draftID)
            } catch {
                // Apple refused: take the version back out so it stays editable. After a dropped
                // connection the submission may have gone through, so leave that alone.
                if error is APIError, let addedItemID { try? await api.removeSubmissionItem(id: addedItemID) }
                throw error
            }
        }
    }

    func cancelReview() async -> Bool {
        guard let version, let submissionID, canCancelReview else { return false }
        return await perform("Removing from review…", success: "Removal from review requested. It can take a minute to show.") {
            // Canceling works on the whole submission, so never pull out things the user didn't pick here.
            let others = try await api.fetchReviewSubmissionItems(submissionID: submissionID)
                .filter { $0.attr("state")?.string != "REMOVED" && $0.relationshipID("appStoreVersion") != version.id }
            guard others.isEmpty else { throw ReleaseError.submissionHasOtherItems(others.count) }
            try await api.cancelReviewSubmission(id: submissionID)
        }
    }

    // MARK: - Going live

    func release() async -> Bool {
        guard let version, isWaitingForRelease else { return false }
        return await perform("Releasing…", success: "Version \(version.attributes.versionString) is being released. It can take up to 24 hours to appear everywhere.") {
            try await api.releaseVersion(versionID: version.id)
        }
    }

    /// `ACTIVE` resumes, `PAUSED` pauses, `COMPLETE` gives the live update to everyone.
    func setLivePhased(_ state: String) async {
        guard let id = livePhasedRelease?.id else { return }
        let success = ["ACTIVE": "Phased release resumed.", "PAUSED": "Phased release paused.", "COMPLETE": "The update is going out to everyone."][state]
        _ = await perform("Updating phased release…", success: success) {
            try await api.setPhasedRelease(id: id, state: state)
        }
    }
}

enum ReleaseError: LocalizedError {
    case unresolvedIssues, draftHasOtherItems
    case submissionHasOtherItems(Int)

    var errorDescription: String? {
        switch self {
        case .unresolvedIssues:
            return "App Review left unresolved issues on an earlier submission. Answer or resubmit it in App Store Connect. Nothing was sent."
        case .draftHasOtherItems:
            return "There's already a draft submission with other items in it, such as an in-app event or purchase. Submitting would send those too, so finish it in App Store Connect. Nothing was sent."
        case .submissionHasOtherItems(let count):
            return "This version was submitted together with \(count) other item\(count == 1 ? "" : "s"), such as an in-app event or purchase. Removing it here would take \(count == 1 ? "that" : "those") out of review too, so do it in App Store Connect. Nothing was changed."
        }
    }
}

// MARK: - Links

/// Opens each metadata link once to catch dead support and privacy pages.
nonisolated enum LinkChecker {
    static func broken(_ links: [String]) async -> [String: String] {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        return await withTaskGroup(of: (String, String?).self) { group in
            var remaining = links.makeIterator()
            func addNext() {
                guard let link = remaining.next() else { return }
                group.addTask { (link, await problem(with: link, session: session)) }
            }
            for _ in 0..<6 { addNext() }
            var result: [String: String] = [:]
            for await (link, reason) in group {
                if let reason { result[link] = reason }
                addNext()
            }
            return result
        }
    }

    /// Only clear failures count. Sites often refuse automated requests (403, 429) while working in a browser.
    private static func problem(with link: String, session: URLSession) async -> String? {
        guard let url = URL(string: link) else { return nil }
        do {
            let (_, response) = try await session.data(from: url)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            return status == 404 || status == 410 || status >= 500 ? "The page answered with HTTP \(status)." : nil
        } catch let error as URLError where error.code == .cannotFindHost || error.code == .cannotConnectToHost {
            return "The site couldn't be reached."
        } catch {
            return nil
        }
    }
}
