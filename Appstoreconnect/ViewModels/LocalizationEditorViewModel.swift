import Foundation
import os

private let logger = Logger(subsystem: "com.appstoreconnect", category: "ViewModel")

struct SaveError: Identifiable, Sendable {
    let id = UUID()
    let locale: String
    let code: String?
    let title: String
    let detail: String
    let field: String?
}

struct LocalizationRow: Identifiable {
    let id: String
    let locale: String
    var whatsNew: String
    var previousWhatsNew: String?
    var appDescription: String
    var keywords: String
    var promotionalText: String
    var previousPromotionalText: String?
    var supportUrl: String
    var marketingUrl: String
}

struct AppInfoRow: Identifiable {
    let id: String
    let locale: String
    var name: String
    var subtitle: String
    var privacyPolicyUrl: String
    var privacyChoicesUrl: String
}

@Observable
final class LocalizationEditorViewModel {
    var localizations: [LocalizationRow] = []
    var appInfoLocalizations: [AppInfoRow] = []
    var editableVersion: AppStoreVersionResource?
    var selectedVersion: AppStoreVersionResource?
    var previousVersion: AppStoreVersionResource?
    var allVersions: [AppStoreVersionResource] = []
    var isLoading = false
    /// True once a load finished, whatever it found. Tells "nothing here" from "not loaded yet".
    private(set) var hasLoaded = false
    /// The last load stopped on an error, as opposed to finding no editable version.
    private(set) var loadFailed = false
    var isSaving = false
    var copyFromPrevious = false {
        didSet { applyCopyToggle() }
    }
    var errorMessage: String?
    var successMessage: String?
    var isAddingLocalization = false
    var importChangedFields: Set<String> = []
    var dirtyVersionLocIDs: Set<String> = []
    var dirtyAppInfoLocIDs: Set<String> = []
    var saveErrors: [SaveError] = []
    /// The JSON import's `"app"` section, held until Save pushes it to App Store Connect.
    var pendingAppSettings: AppSettingsImport?
    /// True while anything typed, generated or imported hasn't been pushed with Save.
    var hasUnsavedChanges: Bool {
        !dirtyVersionLocIDs.isEmpty || !dirtyAppInfoLocIDs.isEmpty || pendingAppSettings != nil
    }
    private(set) var appInfoID: String?
    /// Resolved from the app's own versions on load. Decides which screenshot slots apply.
    private(set) var platform: AppPlatform = .ios
    /// Every platform the app has versions on; more than one offers a choice in the version menu.
    private(set) var availablePlatforms: [AppPlatform] = []
    private var preferredPlatform: AppPlatform?
    /// Goes up with every save, so screens showing the same text know to read it again.
    private(set) var saveCount = 0

    let appName: String
    let profileName: String

    private let api: AppStoreConnectAPI
    private let appID: String
    private var previousLocalizations: [AppStoreVersionLocalizationResource] = []
    /// Rows as App Store Connect has them, by ID, to tell a cleared field from one that was always empty.
    private var savedLocalizations: [String: LocalizationRow] = [:]
    private var savedAppInfo: [String: AppInfoRow] = [:]

    var allLocales: [String] {
        let locales = Set(localizations.map(\.locale))
            .union(appInfoLocalizations.map(\.locale))
        return locales.sorted()
    }

    var availableLocales: [String] {
        let usedLocales = Set(localizations.map(\.locale))
            .union(appInfoLocalizations.map(\.locale))
        return LocaleHelper.appStoreLocales.filter { !usedLocales.contains($0) }
    }

    init(credentials: ProfileCredentials, appID: String, appName: String, profileName: String) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
        self.appName = appName
        self.profileName = profileName
    }

    /// Replaces everything on screen, so unsaved edits are gone afterwards; callers ask first.
    func loadVersionAndLocalizations() async {
        isLoading = true
        loadFailed = false
        errorMessage = nil
        importChangedFields = []
        dirtyVersionLocIDs = []
        dirtyAppInfoLocIDs = []
        pendingAppSettings = nil
        defer {
            hasLoaded = true
            isLoading = false
        }
        do {
            // Read the app's platform off its versions before anything platform-scoped runs — a macOS
            // app record's versions are invisible to an IOS-filtered query, and its localizations
            // (and screenshot sets) hang off those versions.
            let versions = try await api.fetchVersions(appID: appID, platform: nil)
            let resolvedPlatform = AppPlatform.resolve(from: versions, preferring: preferredPlatform)
            platform = resolvedPlatform
            availablePlatforms = AppPlatform.available(in: versions)

            async let editableTask = api.fetchEditableVersion(appID: appID, platform: resolvedPlatform)
            async let previousTask = api.fetchPreviousVersion(appID: appID, platform: resolvedPlatform)
            async let appInfosTask = api.fetchAppInfos(appID: appID)

            let (editable, previous, appInfos) = try await (editableTask, previousTask, appInfosTask)
            editableVersion = editable
            selectedVersion = editable
            previousVersion = previous
            allVersions = versions.filter { $0.attributes.platform == resolvedPlatform.rawValue }

            // Fetch app info localizations (name, subtitle)
            if let appInfo = Self.editableAppInfo(in: appInfos) {
                appInfoID = appInfo.id
                let infoLocs = try await api.fetchAppInfoLocalizations(appInfoID: appInfo.id)
                appInfoLocalizations = mapAppInfoLocalizations(infoLocs)
                rememberSavedRows()
            }

            guard let version = editable else {
                localizations = []
                errorMessage = "No editable version found for this app."
                return
            }

            let locs = try await api.fetchLocalizations(versionID: version.id)

            if let prevVersion = previous {
                previousLocalizations = try await api.fetchLocalizations(versionID: prevVersion.id)
            }

            localizations = mapLocalizations(locs)
            rememberSavedRows()

            // Auto-create missing app info localizations so name/subtitle fields appear for all locales
            if let infoID = appInfoID {
                let existingInfoLocales = Set(appInfoLocalizations.map(\.locale))
                let versionLocales = Set(localizations.map(\.locale))
                let missingLocales = versionLocales.subtracting(existingInfoLocales)
                for locale in missingLocales.sorted() {
                    do {
                        logger.info("Auto-creating app info localization for \(locale)")
                        let infoLoc = try await api.createAppInfoLocalization(appInfoID: infoID, locale: locale, name: appName)
                        appInfoLocalizations.append(AppInfoRow(
                            id: infoLoc.id,
                            locale: infoLoc.attributes.locale,
                            name: infoLoc.attributes.name ?? "",
                            subtitle: infoLoc.attributes.subtitle ?? "",
                            privacyPolicyUrl: infoLoc.attributes.privacyPolicyUrl ?? "",
                            privacyChoicesUrl: infoLoc.attributes.privacyChoicesUrl ?? ""
                        ))
                    } catch let error as APIError {
                        if case .httpError(let code, _) = error, code == 409 {
                            logger.info("App info localization for \(locale) already exists (409)")
                            continue
                        }
                        logger.warning("Failed to create app info localization for \(locale): \(error.localizedDescription)")
                    } catch {
                        logger.warning("Failed to create app info localization for \(locale): \(error.localizedDescription)")
                    }
                }
                appInfoLocalizations.sort { $0.locale < $1.locale }
            }

            // Auto-create missing version localizations so version-detail fields appear for every app-info locale
            let existingVersionLocales = Set(localizations.map(\.locale))
            let appInfoLocalesSet = Set(appInfoLocalizations.map(\.locale))
            let missingFromVersion = appInfoLocalesSet.subtracting(existingVersionLocales)
            for locale in missingFromVersion.sorted() {
                do {
                    logger.info("Auto-creating version localization for \(locale)")
                    let versionLoc = try await api.createVersionLocalization(versionID: version.id, locale: locale)
                    let prevLoc = previousLocalizations.first(where: {
                        $0.attributes.locale == versionLoc.attributes.locale
                    })
                    localizations.append(LocalizationRow(
                        id: versionLoc.id,
                        locale: versionLoc.attributes.locale,
                        whatsNew: versionLoc.attributes.whatsNew ?? "",
                        previousWhatsNew: prevLoc?.attributes.whatsNew,
                        appDescription: versionLoc.attributes.description ?? "",
                        keywords: versionLoc.attributes.keywords ?? "",
                        promotionalText: versionLoc.attributes.promotionalText ?? "",
                        previousPromotionalText: prevLoc?.attributes.promotionalText,
                        supportUrl: versionLoc.attributes.supportUrl ?? "",
                        marketingUrl: versionLoc.attributes.marketingUrl ?? ""
                    ))
                } catch let error as APIError {
                    if case .httpError(let code, _) = error, code == 409 {
                        logger.info("Version localization for \(locale) already exists (409)")
                        continue
                    }
                    logger.warning("Failed to create version localization for \(locale): \(error.localizedDescription)")
                } catch {
                    logger.warning("Failed to create version localization for \(locale): \(error.localizedDescription)")
                }
            }
            localizations.sort { $0.locale < $1.locale }
            rememberSavedRows()

        } catch {
            loadFailed = true
            errorMessage = error.localizedDescription
        }
    }

    /// Shows the app's versions on another platform. Unsaved edits are lost; callers ask first.
    func switchToPlatform(_ platform: AppPlatform) async {
        preferredPlatform = platform
        successMessage = nil
        await loadVersionAndLocalizations()
    }

    /// Takes the rows without unsaved edits as what App Store Connect has, except those it left as they were.
    private func rememberSavedRows(except unchanged: Set<String> = []) {
        for row in localizations where !dirtyVersionLocIDs.contains(row.id) { savedLocalizations[row.id] = row }
        for row in appInfoLocalizations where !dirtyAppInfoLocIDs.contains(row.id) && !unchanged.contains(row.id) { savedAppInfo[row.id] = row }
    }

    /// The ASO optimizer wrote a keyword field directly. Without this, the next save of that language
    /// would send the old keywords again. Keywords being edited here are left as typed.
    func keywordsWereSaved(localizationID: String, keywords: String) {
        guard let index = localizations.firstIndex(where: { $0.id == localizationID }) else { return }
        let before = savedLocalizations[localizationID]?.keywords
        if before == nil || localizations[index].keywords == before { localizations[index].keywords = keywords }
        savedLocalizations[localizationID]?.keywords = keywords
    }

    /// The appInfo that goes out with the next version, not the live one.
    static func editableAppInfo(in appInfos: [AppInfoResource]) -> AppInfoResource? {
        let editableStates: Set<String> = [
            "PREPARE_FOR_SUBMISSION", "WAITING_FOR_REVIEW", "IN_REVIEW",
            "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED",
            "READY_FOR_REVIEW",
        ]
        return appInfos.first(where: {
            if let state = $0.attributes.appStoreState { return editableStates.contains(state) }
            return false
        }) ?? appInfos.first
    }

    /// Picks up new version states (submitted, released…) without touching the text being edited.
    func refreshVersionStates() async {
        guard let versions = try? await api.fetchVersions(appID: appID, platform: platform) else { return }
        allVersions = versions
        func updated(_ version: AppStoreVersionResource?) -> AppStoreVersionResource? {
            versions.first { $0.id == version?.id } ?? version
        }
        editableVersion = updated(editableVersion)
        selectedVersion = updated(selectedVersion)
        previousVersion = updated(previousVersion)
    }

    // MARK: - New version

    /// States in which a version is still on its way to (or waiting at) the App Store. App Store
    /// Connect allows only one such version per platform, so a new one can't be created meanwhile.
    static let inFlightStates: Set<String> = [
        "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "IN_REVIEW",
        "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY",
        "WAITING_FOR_EXPORT_COMPLIANCE", "PENDING_DEVELOPER_RELEASE", "PENDING_APPLE_RELEASE",
        "PROCESSING_FOR_DISTRIBUTION", "ACCEPTED",
    ]

    /// The version that prevents creating a new one, if any.
    var blockingVersion: AppStoreVersionResource? {
        allVersions.first { Self.inFlightStates.contains($0.attributes.appVersionState ?? "") }
    }

    var latestVersionString: String? {
        allVersions
            .map(\.attributes.versionString)
            .max { $0.compare($1, options: .numeric) == .orderedAscending }
    }

    enum VersionBump { case patch, minor, major }

    /// "2.0.6" → patch 2.0.7, minor 2.1.0, major 3.0.0.
    static func bump(_ version: String, _ part: VersionBump) -> String {
        var parts = version.split(separator: ".").compactMap { Int($0) }
        while parts.count < 3 { parts.append(0) }
        switch part {
        case .patch: parts[2] += 1
        case .minor: parts[1] += 1; parts[2] = 0
        case .major: parts[0] += 1; parts[1] = 0; parts[2] = 0
        }
        return parts.prefix(3).map(String.init).joined(separator: ".")
    }

    /// Up to three dot-separated numbers, higher than every existing version.
    func validateNewVersion(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        guard trimmed.range(of: #"^\d+(\.\d+){0,2}$"#, options: .regularExpression) != nil else {
            return "Use up to three numbers separated by dots, e.g. 2.0.7."
        }
        if let latest = latestVersionString, trimmed.compare(latest, options: .numeric) != .orderedDescending {
            return "Must be higher than the latest version, \(latest)."
        }
        return nil
    }

    /// Creates the version, then reloads so the editor (and sidebar) switch to it.
    /// Returns an error message, or nil on success.
    func createVersion(versionString: String, releaseType: String, scheduledDate: Date?, copyright: String) async -> String? {
        let trimmed = versionString.trimmingCharacters(in: .whitespaces)
        if let problem = validateNewVersion(trimmed) { return problem }
        do {
            let created = try await api.createVersion(
                appID: appID,
                platform: platform,
                versionString: trimmed,
                releaseType: releaseType,
                earliestReleaseDate: releaseType == "SCHEDULED" ? scheduledDate : nil,
                copyright: copyright.trimmingCharacters(in: .whitespaces).isEmpty ? nil : copyright
            )
            await loadVersionAndLocalizations()
            successMessage = "Version \(created.attributes.versionString) created. Add What's New and attach a build before submitting."
            return nil
        } catch let APIError.httpError(status, body) {
            if let data = body.data(using: .utf8),
               let parsed = try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: data),
               let first = parsed.errors.first {
                return "App Store Connect refused (HTTP \(status)): \(first.detail ?? first.title ?? "unknown error")"
            }
            return "App Store Connect refused the new version (HTTP \(status))."
        } catch {
            return error.localizedDescription
        }
    }

    private func mapAppInfoLocalizations(_ locs: [AppInfoLocalizationResource]) -> [AppInfoRow] {
        locs.map { loc in
            AppInfoRow(
                id: loc.id,
                locale: loc.attributes.locale,
                name: loc.attributes.name ?? "",
                subtitle: loc.attributes.subtitle ?? "",
                privacyPolicyUrl: loc.attributes.privacyPolicyUrl ?? "",
                privacyChoicesUrl: loc.attributes.privacyChoicesUrl ?? ""
            )
        }.sorted { $0.locale < $1.locale }
    }

    func switchToVersion(_ version: AppStoreVersionResource) async {
        selectedVersion = version
        isLoading = true
        errorMessage = nil
        successMessage = nil
        // Names and subtitles belong to the app, not the version, so they stay on screen after the
        // switch. Reload them if edited, or discarded text would still show as if it were saved.
        let discardsAppInfo = !dirtyAppInfoLocIDs.isEmpty
        importChangedFields = []
        dirtyVersionLocIDs = []
        dirtyAppInfoLocIDs = []
        pendingAppSettings = nil
        do {
            let locs = try await api.fetchLocalizations(versionID: version.id)
            localizations = mapLocalizations(locs)
            if discardsAppInfo, let appInfoID {
                appInfoLocalizations = mapAppInfoLocalizations(try await api.fetchAppInfoLocalizations(appInfoID: appInfoID))
            }
            rememberSavedRows()
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }

    func saveAll() async {
        let versionLocsToSave = localizations.filter { dirtyVersionLocIDs.contains($0.id) }
        let appInfoLocsToSave = appInfoLocalizations.filter { dirtyAppInfoLocIDs.contains($0.id) }

        guard !versionLocsToSave.isEmpty || !appInfoLocsToSave.isEmpty || pendingAppSettings != nil else {
            importChangedFields = []
            successMessage = "No changes to save."
            return
        }

        isSaving = true
        errorMessage = nil
        successMessage = nil
        saveErrors = []
        var appInfoSkipped = false
        var whatsNewSkipped = false
        var savedCount = 0
        var ignoredByAPI: Set<String> = []
        // Refused languages keep their unsaved mark, so the next save sends them again.
        var failedVersionLocIDs: Set<String> = []
        var failedAppInfoLocIDs: Set<String> = []
        var unchangedAppInfoLocIDs: Set<String> = []

        for loc in versionLocsToSave {
            var attrs: [String: String?] = [:]
            let saved = savedLocalizations[loc.id]
            if !loc.whatsNew.isEmpty && !whatsNewSkipped { attrs["whatsNew"] = loc.whatsNew }
            if !loc.appDescription.isEmpty { attrs["description"] = loc.appDescription }
            if !loc.promotionalText.isEmpty { attrs["promotionalText"] = loc.promotionalText }
            if !loc.keywords.isEmpty { attrs["keywords"] = loc.keywords }
            if !loc.supportUrl.isEmpty { attrs["supportUrl"] = loc.supportUrl }
            if !loc.marketingUrl.isEmpty {
                attrs["marketingUrl"] = loc.marketingUrl
            } else if saved?.marketingUrl.isEmpty == false {
                attrs.updateValue(nil, forKey: "marketingUrl")
            }
            guard !attrs.isEmpty else { continue }
            logger.info("Saving version loc \(loc.locale): \(attrs.keys.sorted().joined(separator: ", "))")
            do {
                try await api.patchVersionLocalization(localizationID: loc.id, attributes: attrs)
                savedCount += 1
            } catch let error as APIError {
                if case .httpError(let code, let body) = error, code == 409, body.contains("whatsNew") {
                    logger.warning("whatsNew not editable (409) for \(loc.locale), retrying without whatsNew")
                    whatsNewSkipped = true
                    attrs.removeValue(forKey: "whatsNew")
                    if !attrs.isEmpty {
                        do {
                            try await api.patchVersionLocalization(localizationID: loc.id, attributes: attrs)
                            savedCount += 1
                        } catch {
                            failedVersionLocIDs.insert(loc.id)
                            recordSaveError(for: loc.locale, error: error)
                        }
                    }
                    continue
                }
                failedVersionLocIDs.insert(loc.id)
                recordSaveError(for: loc.locale, error: error)
            } catch {
                failedVersionLocIDs.insert(loc.id)
                recordSaveError(for: loc.locale, error: error)
            }
        }

        for info in appInfoLocsToSave {
            var attrs: [String: String?] = [:]
            let saved = savedAppInfo[info.id]
            if !info.name.isEmpty { attrs["name"] = info.name }
            if !info.subtitle.isEmpty { attrs["subtitle"] = info.subtitle }
            if !info.privacyPolicyUrl.isEmpty {
                attrs["privacyPolicyUrl"] = info.privacyPolicyUrl
            } else if saved?.privacyPolicyUrl.isEmpty == false {
                attrs.updateValue(nil, forKey: "privacyPolicyUrl")
            }
            if !info.privacyChoicesUrl.isEmpty {
                attrs["privacyChoicesUrl"] = info.privacyChoicesUrl
            } else if saved?.privacyChoicesUrl.isEmpty == false {
                attrs.updateValue(nil, forKey: "privacyChoicesUrl")
            }
            guard !attrs.isEmpty else { continue }
            logger.info("Saving app info loc \(info.locale): \(attrs.keys.sorted().joined(separator: ", "))")
            do {
                let ignoredFields = try await api.patchAppInfoLocalization(localizationID: info.id, attributes: attrs)
                if !ignoredFields.isEmpty {
                    logger.warning("App info loc \(info.locale): API silently ignored fields: \(ignoredFields.sorted().joined(separator: ", "))")
                    ignoredByAPI.formUnion(ignoredFields)
                    unchangedAppInfoLocIDs.insert(info.id)
                }
                savedCount += 1
            } catch let error as APIError {
                if case .httpError(let code, _) = error, code == 409 {
                    logger.warning("App info loc \(info.locale) not editable (409), skipping name/subtitle")
                    appInfoSkipped = true
                    unchangedAppInfoLocIDs.insert(info.id)
                    continue
                }
                failedAppInfoLocIDs.insert(info.id)
                recordSaveError(for: info.locale, error: error)
            } catch {
                failedAppInfoLocIDs.insert(info.id)
                recordSaveError(for: info.locale, error: error)
            }
        }

        var appSettingsSaved: [String] = []
        if let settings = pendingAppSettings {
            let (saved, unsaved) = await saveAppSettings(settings)
            appSettingsSaved = saved
            pendingAppSettings = unsaved.hasAnyField ? unsaved : nil
        }

        dirtyVersionLocIDs = failedVersionLocIDs
        dirtyAppInfoLocIDs = failedAppInfoLocIDs
        let failedLocales = Set(localizations.filter { failedVersionLocIDs.contains($0.id) }.map(\.locale))
            .union(appInfoLocalizations.filter { failedAppInfoLocIDs.contains($0.id) }.map(\.locale))
        importChangedFields = importChangedFields.filter { field in failedLocales.contains { field.hasPrefix("\($0):") } }
        rememberSavedRows(except: unchangedAppInfoLocIDs)
        saveCount += 1
        var notes: [String] = []
        if !appSettingsSaved.isEmpty { notes.append("App settings saved: \(appSettingsSaved.joined(separator: ", "))") }
        if whatsNewSkipped { notes.append("What's New not editable (no build attached)") }
        if appInfoSkipped { notes.append("Name/subtitle not editable in current state") }
        if !ignoredByAPI.isEmpty { notes.append("App Store Connect ignored the changes to \(ignoredByAPI.sorted().joined(separator: ", "))") }

        if saveErrors.isEmpty {
            if notes.isEmpty {
                successMessage = "Saved \(savedCount) locale\(savedCount == 1 ? "" : "s") successfully."
            } else {
                successMessage = "Saved \(savedCount) locale\(savedCount == 1 ? "" : "s"). \(notes.joined(separator: ". "))."
            }
        } else {
            let errCount = saveErrors.count
            if savedCount > 0 {
                errorMessage = "Saved \(savedCount) locale\(savedCount == 1 ? "" : "s"). \(errCount) error\(errCount == 1 ? "" : "s") — see details."
            } else {
                errorMessage = "\(errCount) error\(errCount == 1 ? "" : "s") — see details."
            }
        }
        isSaving = false
    }

    /// Pushes each part of the `"app"` section separately so one rejected part doesn't block the
    /// rest. Returns the names of the parts that went through and the settings that didn't; failures
    /// land in `saveErrors`.
    private func saveAppSettings(_ settings: AppSettingsImport) async -> (saved: [String], unsaved: AppSettingsImport) {
        var saved: [String] = []
        var unsaved = settings
        let label = "App settings"

        if settings.primaryCategory != nil || settings.secondaryCategory != nil {
            if let appInfoID {
                do {
                    try await api.patchAppInfoCategories(appInfoID: appInfoID, primary: settings.primaryCategory, secondary: settings.secondaryCategory)
                    saved.append("categories")
                    unsaved.primaryCategory = nil
                    unsaved.secondaryCategory = nil
                } catch { recordSaveError(for: "\(label) · categories", error: error) }
            } else {
                saveErrors.append(SaveError(locale: label, code: nil, title: "Categories skipped", detail: "No editable App Information record was found.", field: "primaryCategory"))
            }
        }

        if let rights = settings.contentRightsDeclaration {
            do {
                try await api.patchApp(appID: appID, attributes: ["contentRightsDeclaration": .string(rights)])
                saved.append("content rights")
                unsaved.contentRightsDeclaration = nil
            } catch { recordSaveError(for: "\(label) · content rights", error: error) }
        }

        let versionAttrs = settings.versionAttributes
        if !versionAttrs.isEmpty {
            if let versionID = editableVersion?.id {
                do {
                    try await api.patchVersion(versionID: versionID, attributes: versionAttrs)
                    saved.append(versionAttrs.keys.sorted().joined(separator: "/"))
                    unsaved.copyright = nil
                    unsaved.releaseType = nil
                    unsaved.earliestReleaseDate = nil
                } catch { recordSaveError(for: "\(label) · version", error: error) }
            } else {
                saveErrors.append(SaveError(locale: label, code: nil, title: "Version fields skipped", detail: "Copyright and release settings need an editable version. Create one first.", field: nil))
            }
        }

        if let ageRating = settings.ageRating, !ageRating.isEmpty {
            if let appInfoID {
                do {
                    try await api.patchAgeRating(appInfoID: appInfoID, attributes: ageRating)
                    saved.append("age rating")
                    unsaved.ageRating = nil
                } catch let APIError.httpError(status, body) where body.contains("ENTITY_ERROR.ATTRIBUTE.REQUIRED") {
                    let missing = (try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: Data(body.utf8)))?
                        .errors.compactMap { $0.source?.pointer?.components(separatedBy: "/").last } ?? []
                    saveErrors.append(SaveError(
                        locale: "\(label) · age rating", code: "HTTP \(status)",
                        title: "Age rating needs every question answered",
                        detail: "Add these to \"ageRating\" in the JSON: \(missing.sorted().joined(separator: ", ")). Yes/no questions take true/false; content questions take NONE, INFREQUENT_OR_MILD or FREQUENT_OR_INTENSE.",
                        field: missing.first
                    ))
                } catch { recordSaveError(for: "\(label) · age rating", error: error) }
            } else {
                saveErrors.append(SaveError(locale: label, code: nil, title: "Age rating skipped", detail: "No editable App Information record was found.", field: "ageRating"))
            }
        }
        return (saved, unsaved)
    }

    private func recordSaveError(for locale: String, error: Error) {
        logger.error("Save failed for \(locale): \(error.localizedDescription)")
        if let apiError = error as? APIError, case .httpError(let status, let body) = apiError {
            if let data = body.data(using: .utf8),
               let resp = try? JSONDecoder().decode(JSONAPIErrorResponse.self, from: data),
               !resp.errors.isEmpty {
                for err in resp.errors {
                    saveErrors.append(SaveError(
                        locale: locale,
                        code: err.code,
                        title: err.title ?? "HTTP \(status)",
                        detail: err.detail ?? body,
                        field: err.source?.pointer?.components(separatedBy: "/").last
                    ))
                }
                return
            }
            saveErrors.append(SaveError(
                locale: locale,
                code: nil,
                title: "HTTP \(status)",
                detail: body,
                field: nil
            ))
        } else {
            saveErrors.append(SaveError(
                locale: locale,
                code: nil,
                title: "Error",
                detail: error.localizedDescription,
                field: nil
            ))
        }
    }

    func saveLocalizations() async {
        await saveAll()
    }

    func addLocalizations(locales: Set<String>) async {
        guard let versionID = editableVersion?.id else { return }
        isAddingLocalization = true
        errorMessage = nil
        var addedCount = 0
        var rejectedLocales: [String] = []
        let existingVersionLocales = Set(localizations.map(\.locale))
        let existingInfoLocales = Set(appInfoLocalizations.map(\.locale))
        for locale in locales.sorted() {
            do {
                if !existingVersionLocales.contains(locale) {
                    let versionLoc = try await api.createVersionLocalization(versionID: versionID, locale: locale)
                    let prevLoc = previousLocalizations.first(where: {
                        $0.attributes.locale == versionLoc.attributes.locale
                    })
                    var row = LocalizationRow(
                        id: versionLoc.id,
                        locale: versionLoc.attributes.locale,
                        whatsNew: versionLoc.attributes.whatsNew ?? "",
                        previousWhatsNew: prevLoc?.attributes.whatsNew,
                        appDescription: versionLoc.attributes.description ?? "",
                        keywords: versionLoc.attributes.keywords ?? "",
                        promotionalText: versionLoc.attributes.promotionalText ?? "",
                        previousPromotionalText: prevLoc?.attributes.promotionalText,
                        supportUrl: versionLoc.attributes.supportUrl ?? "",
                        marketingUrl: versionLoc.attributes.marketingUrl ?? ""
                    )
                    if copyFromPrevious {
                        if let prev = row.previousWhatsNew, !prev.isEmpty, row.whatsNew.isEmpty {
                            row.whatsNew = prev
                            dirtyVersionLocIDs.insert(row.id)
                            importChangedFields.insert("\(row.locale):whatsNew")
                        }
                        if let prev = row.previousPromotionalText, !prev.isEmpty, row.promotionalText.isEmpty {
                            row.promotionalText = prev
                            dirtyVersionLocIDs.insert(row.id)
                            importChangedFields.insert("\(row.locale):promotionalText")
                        }
                    }
                    localizations.append(row)
                }

                if let infoID = appInfoID, !existingInfoLocales.contains(locale) {
                    let infoLoc = try await api.createAppInfoLocalization(appInfoID: infoID, locale: locale, name: appName)
                    appInfoLocalizations.append(AppInfoRow(
                        id: infoLoc.id,
                        locale: infoLoc.attributes.locale,
                        name: infoLoc.attributes.name ?? "",
                        subtitle: infoLoc.attributes.subtitle ?? "",
                        privacyPolicyUrl: infoLoc.attributes.privacyPolicyUrl ?? "",
                        privacyChoicesUrl: infoLoc.attributes.privacyChoicesUrl ?? ""
                    ))
                }
                addedCount += 1
            } catch let error as APIError {
                if case .httpError(let code, let body) = error, code == 409 {
                    // 409 can mean "already exists" (benign) or "invalid locale" / other conflict.
                    // Only swallow it when Apple's body actually indicates a duplicate.
                    let lower = body.lowercased()
                    let alreadyExists = lower.contains("already exists")
                        || lower.contains("already_exists")
                        || lower.contains("entity_exists")
                        || lower.contains("duplicate")
                    if alreadyExists {
                        addedCount += 1
                        continue
                    }
                    logger.error("Create localization rejected (409) for \(locale): \(body)")
                    rejectedLocales.append(locale)
                    continue
                }
                errorMessage = error.localizedDescription
                break
            } catch {
                errorMessage = error.localizedDescription
                break
            }
        }
        localizations.sort { $0.locale < $1.locale }
        appInfoLocalizations.sort { $0.locale < $1.locale }
        if addedCount > 0 {
            successMessage = "Added \(addedCount) localization\(addedCount == 1 ? "" : "s")."
        }
        rememberSavedRows()
        if !rejectedLocales.isEmpty {
            errorMessage = "App Store Connect rejected these locales: \(rejectedLocales.joined(separator: ", ")). They may not be supported yet by the API."
        }
        isAddingLocalization = false
    }

    func applyTranslations(_ translations: [String: String]) {
        for (locale, text) in translations {
            if let index = localizations.firstIndex(where: { $0.locale == locale }) {
                localizations[index].whatsNew = text
                dirtyVersionLocIDs.insert(localizations[index].id)
            }
        }
    }

    func applyPromotionalTexts(_ texts: [String: String]) {
        for (locale, text) in texts {
            if let index = localizations.firstIndex(where: { $0.locale == locale }) {
                localizations[index].promotionalText = text
                dirtyVersionLocIDs.insert(localizations[index].id)
            }
        }
    }

    @discardableResult
    func applyImportedLocalizations(_ data: [String: LocalizationImport]) -> Int {
        importChangedFields = []
        var changeCount = 0
        for (locale, imported) in data {
            // Update version localizations
            if let index = localizations.firstIndex(where: { $0.locale == locale }) {
                if let whatsNew = imported.whatsNew, whatsNew != localizations[index].whatsNew {
                    localizations[index].whatsNew = whatsNew
                    importChangedFields.insert("\(locale):whatsNew")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
                if let description = imported.description, description != localizations[index].appDescription {
                    localizations[index].appDescription = description
                    importChangedFields.insert("\(locale):description")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
                if let keywords = imported.keywords, keywords != localizations[index].keywords {
                    localizations[index].keywords = keywords
                    importChangedFields.insert("\(locale):keywords")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
                if let promotionalText = imported.promotionalText, promotionalText != localizations[index].promotionalText {
                    localizations[index].promotionalText = promotionalText
                    importChangedFields.insert("\(locale):promotionalText")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
                if let supportUrl = imported.supportUrl, supportUrl != localizations[index].supportUrl {
                    localizations[index].supportUrl = supportUrl
                    importChangedFields.insert("\(locale):supportUrl")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
                if let marketingUrl = imported.marketingUrl, marketingUrl != localizations[index].marketingUrl {
                    localizations[index].marketingUrl = marketingUrl
                    importChangedFields.insert("\(locale):marketingUrl")
                    dirtyVersionLocIDs.insert(localizations[index].id)
                    changeCount += 1
                }
            }
            // Update app info localizations (name, subtitle)
            if let index = appInfoLocalizations.firstIndex(where: { $0.locale == locale }) {
                if let name = imported.name, name != appInfoLocalizations[index].name {
                    appInfoLocalizations[index].name = name
                    importChangedFields.insert("\(locale):name")
                    dirtyAppInfoLocIDs.insert(appInfoLocalizations[index].id)
                    changeCount += 1
                }
                if let subtitle = imported.subtitle, subtitle != appInfoLocalizations[index].subtitle {
                    appInfoLocalizations[index].subtitle = subtitle
                    importChangedFields.insert("\(locale):subtitle")
                    dirtyAppInfoLocIDs.insert(appInfoLocalizations[index].id)
                    changeCount += 1
                }
                if let privacyPolicyUrl = imported.privacyPolicyUrl, privacyPolicyUrl != appInfoLocalizations[index].privacyPolicyUrl {
                    appInfoLocalizations[index].privacyPolicyUrl = privacyPolicyUrl
                    importChangedFields.insert("\(locale):privacyPolicyUrl")
                    dirtyAppInfoLocIDs.insert(appInfoLocalizations[index].id)
                    changeCount += 1
                }
                if let privacyChoicesUrl = imported.privacyChoicesUrl, privacyChoicesUrl != appInfoLocalizations[index].privacyChoicesUrl {
                    appInfoLocalizations[index].privacyChoicesUrl = privacyChoicesUrl
                    importChangedFields.insert("\(locale):privacyChoicesUrl")
                    dirtyAppInfoLocIDs.insert(appInfoLocalizations[index].id)
                    changeCount += 1
                }
            }
        }
        return changeCount
    }

    private func mapLocalizations(_ locs: [AppStoreVersionLocalizationResource]) -> [LocalizationRow] {
        locs.map { loc in
            let prevLoc = previousLocalizations.first(where: {
                $0.attributes.locale == loc.attributes.locale
            })

            return LocalizationRow(
                id: loc.id,
                locale: loc.attributes.locale,
                whatsNew: loc.attributes.whatsNew ?? "",
                previousWhatsNew: prevLoc?.attributes.whatsNew,
                appDescription: loc.attributes.description ?? "",
                keywords: loc.attributes.keywords ?? "",
                promotionalText: loc.attributes.promotionalText ?? "",
                previousPromotionalText: prevLoc?.attributes.promotionalText,
                supportUrl: loc.attributes.supportUrl ?? "",
                marketingUrl: loc.attributes.marketingUrl ?? ""
            )
        }.sorted { $0.locale < $1.locale }
    }

    private func applyCopyToggle() {
        guard copyFromPrevious else { return }
        for i in localizations.indices {
            if let prev = localizations[i].previousWhatsNew,
               !prev.isEmpty,
               localizations[i].whatsNew != prev {
                localizations[i].whatsNew = prev
                dirtyVersionLocIDs.insert(localizations[i].id)
                importChangedFields.insert("\(localizations[i].locale):whatsNew")
            }
            if let prev = localizations[i].previousPromotionalText,
               !prev.isEmpty,
               localizations[i].promotionalText != prev {
                localizations[i].promotionalText = prev
                dirtyVersionLocIDs.insert(localizations[i].id)
                importChangedFields.insert("\(localizations[i].locale):promotionalText")
            }
        }
    }
}
