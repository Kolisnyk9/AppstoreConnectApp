import Foundation
import os

private nonisolated(unsafe) let logger = Logger(subsystem: "com.appstoreconnect", category: "API")

final class AppStoreConnectAPI: Sendable {
    private let baseURL = "https://api.appstoreconnect.apple.com/v1"
    private let session: URLSession
    private let credentials: ProfileCredentials

    nonisolated init(credentials: ProfileCredentials) {
        self.credentials = credentials
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120     // chunk PUTs to Apple's CDN can stall on slow links
        config.timeoutIntervalForResource = 600
        self.session = URLSession(configuration: config)
    }

    /// Max time we're willing to sit waiting for a single 429 retry. ASC sometimes returns very long
    /// Retry-After values (10+ minutes) when a team's hourly quota is exhausted — we'd rather fail fast
    /// and let the user retry later than freeze the UI.
    nonisolated private static let maxRetryWaitSeconds: Double = 60

    /// Wrap `session.data(for:)` with retry on transient network errors (timeout, dropped connection)
    /// and ASC rate-limit responses (HTTP 429). On 429, honors the `Retry-After` header if present (up
    /// to `maxRetryWaitSeconds`), otherwise backs off 5s → 15s → 45s across up to 4 attempts. If ASC
    /// signals a cooldown longer than `maxRetryWaitSeconds`, throws the 429 immediately instead of waiting.
    nonisolated private func dataWithRetry(for request: URLRequest) async throws -> (Data, URLResponse) {
        let maxAttempts = 4
        var lastThrown: Error?
        for attempt in 1...maxAttempts {
            do {
                let (data, response) = try await session.data(for: request)
                if let http = response as? HTTPURLResponse, http.statusCode == 429 {
                    let requested = Self.parseRetryAfter(http)
                    if let requested, requested > Self.maxRetryWaitSeconds {
                        logger.error("ASC 429 on \(request.url?.absoluteString ?? "?") — Retry-After \(requested, format: .fixed(precision: 0))s exceeds \(Self.maxRetryWaitSeconds, format: .fixed(precision: 0))s cap, aborting")
                        try Self.throwHTTPError(status: 429, data: data)
                    }
                    if attempt < maxAttempts {
                        let delay = min(requested ?? Self.backoffSeconds(for: attempt), Self.maxRetryWaitSeconds)
                        logger.warning("429 rate-limited on \(request.url?.absoluteString ?? "?"), waiting \(delay, format: .fixed(precision: 1))s before retry \(attempt)/\(maxAttempts - 1)")
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        continue
                    }
                }
                return (data, response)
            } catch let urlError as URLError where Self.isTransient(urlError) {
                lastThrown = urlError
                if attempt < maxAttempts {
                    let delay = Self.backoffSeconds(for: attempt)
                    logger.warning("Transient network error (\(urlError.code.rawValue)) on \(request.url?.absoluteString ?? "?"), retry \(attempt)/\(maxAttempts - 1) after \(delay, format: .fixed(precision: 1))s")
                    try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                    continue
                }
                throw urlError
            }
        }
        if let err = lastThrown { throw err }
        throw URLError(.unknown)
    }

    nonisolated private static func throwHTTPError(status: Int, data: Data) throws -> Never {
        let body = String(data: data, encoding: .utf8) ?? ""
        throw APIError.httpError(statusCode: status, body: body)
    }

    nonisolated private static func parseRetryAfter(_ http: HTTPURLResponse) -> Double? {
        guard let header = http.value(forHTTPHeaderField: "Retry-After"),
              let seconds = Double(header) else { return nil }
        return seconds
    }

    nonisolated private static func backoffSeconds(for attempt: Int) -> Double {
        let schedule = [5.0, 15.0, 45.0]
        return schedule[min(attempt - 1, schedule.count - 1)]
    }

    nonisolated private static func isTransient(_ error: URLError) -> Bool {
        switch error.code {
        case .timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet, .dnsLookupFailed:
            return true
        default:
            return false
        }
    }

    // MARK: - Public API

    nonisolated func fetchApps() async throws -> [AppResource] {
        let url = "\(baseURL)/apps?fields[apps]=name,bundleId&limit=200"
        let response: JSONAPIListResponse<AppResource> = try await request(url: url)
        return response.data
    }

    /// The localization a storefront falls back to when it has none of its own.
    nonisolated func fetchPrimaryLocale(appID: String) async throws -> String? {
        let url = "\(baseURL)/apps/\(appID)?fields[apps]=primaryLocale"
        let response: JSONAPIResponse<AppPrimaryLocaleResource> = try await request(url: url)
        return response.data.attributes.primaryLocale
    }

    private nonisolated static let versionFields = "fields[appStoreVersions]=versionString,appVersionState,platform,createdDate,releaseType,earliestReleaseDate,copyright"

    nonisolated func fetchEditableVersion(appID: String, platform: AppPlatform) async throws -> AppStoreVersionResource? {
        let states = [
            "PREPARE_FOR_SUBMISSION",
            "WAITING_FOR_REVIEW",
            "IN_REVIEW",
            "DEVELOPER_REJECTED",
            "REJECTED",
            "METADATA_REJECTED",
            "INVALID_BINARY",
        ]
        let filter = states.joined(separator: ",")
        let url = "\(baseURL)/apps/\(appID)/appStoreVersions?filter[appVersionState]=\(filter)&filter[platform]=\(platform.rawValue)&\(Self.versionFields)&limit=1"
        let response: JSONAPIListResponse<AppStoreVersionResource> = try await request(url: url)
        return response.data.first
    }

    /// Pass `platform: nil` to see every platform's versions at once — that's how an app record's own
    /// platform gets discovered, before the platform-scoped fetches above can run.
    nonisolated func fetchVersions(appID: String, platform: AppPlatform?) async throws -> [AppStoreVersionResource] {
        var url = "\(baseURL)/apps/\(appID)/appStoreVersions?\(Self.versionFields)&limit=200"
        if let platform { url += "&filter[platform]=\(platform.rawValue)" }
        let response: JSONAPIListResponse<AppStoreVersionResource> = try await request(url: url)
        return response.data
    }

    /// Creates a new App Store version. App Store Connect copies the previous version's metadata
    /// (description, keywords, screenshots…) into it; What's New and the build are left to fill.
    nonisolated func createVersion(
        appID: String,
        platform: AppPlatform,
        versionString: String,
        releaseType: String,
        earliestReleaseDate: Date?,
        copyright: String?
    ) async throws -> AppStoreVersionResource {
        let body = AppStoreVersionCreateRequest(
            appID: appID,
            platform: platform.rawValue,
            versionString: versionString,
            releaseType: releaseType,
            earliestReleaseDate: earliestReleaseDate.map { ISO8601DateFormatter().string(from: $0) },
            copyright: copyright
        )
        let response: JSONAPIResponse<AppStoreVersionResource> = try await postRequest(url: "\(baseURL)/appStoreVersions", body: body)
        return response.data
    }

    nonisolated func fetchPreviousVersion(appID: String, platform: AppPlatform) async throws -> AppStoreVersionResource? {
        let url = "\(baseURL)/apps/\(appID)/appStoreVersions?filter[appVersionState]=READY_FOR_DISTRIBUTION&filter[platform]=\(platform.rawValue)&\(Self.versionFields)&limit=1"
        let response: JSONAPIListResponse<AppStoreVersionResource> = try await request(url: url)
        return response.data.first
    }

    nonisolated func fetchLocalizations(versionID: String) async throws -> [AppStoreVersionLocalizationResource] {
        let url = "\(baseURL)/appStoreVersions/\(versionID)/appStoreVersionLocalizations?fields[appStoreVersionLocalizations]=locale,whatsNew,description,keywords,promotionalText,supportUrl,marketingUrl&limit=200"
        let response: JSONAPIListResponse<AppStoreVersionLocalizationResource> = try await request(url: url)
        return response.data
    }

    nonisolated func fetchAppInfos(appID: String) async throws -> [AppInfoResource] {
        let url = "\(baseURL)/apps/\(appID)/appInfos?fields[appInfos]=appStoreState&limit=10"
        let response: JSONAPIListResponse<AppInfoResource> = try await request(url: url)
        return response.data
    }

    nonisolated func fetchAppInfoLocalizations(appInfoID: String) async throws -> [AppInfoLocalizationResource] {
        let url = "\(baseURL)/appInfos/\(appInfoID)/appInfoLocalizations?fields[appInfoLocalizations]=locale,name,subtitle,privacyPolicyUrl,privacyChoicesUrl&limit=200"
        let response: JSONAPIListResponse<AppInfoLocalizationResource> = try await request(url: url)
        return response.data
    }

    nonisolated func patchVersionLocalization(localizationID: String, attributes: [String: String?]) async throws {
        let url = "\(baseURL)/appStoreVersionLocalizations/\(localizationID)"
        let body = FlexiblePatchRequest(type: "appStoreVersionLocalizations", id: localizationID, attributes: attributes)
        try await patchRequest(url: url, body: body)
    }

    /// Returns set of attribute names that the API silently ignored (sent but not reflected in response).
    nonisolated func patchAppInfoLocalization(localizationID: String, attributes: [String: String?]) async throws -> Set<String> {
        let url = "\(baseURL)/appInfoLocalizations/\(localizationID)"
        let body = FlexiblePatchRequest(type: "appInfoLocalizations", id: localizationID, attributes: attributes)
        let responseData = try await patchRequestReturningData(url: url, body: body)

        // Verify which attributes were actually persisted
        var ignoredFields: Set<String> = []
        if let json = try? JSONSerialization.jsonObject(with: responseData) as? [String: Any],
           let data = json["data"] as? [String: Any],
           let respAttrs = data["attributes"] as? [String: Any] {
            for (key, sentValue) in attributes {
                if let returnedValue = respAttrs[key] as? String {
                    if returnedValue != sentValue ?? "" {
                        logger.warning("App info loc field '\(key)' was not updated: sent='\((sentValue ?? "").prefix(40))' got='\(returnedValue.prefix(40))'")
                        ignoredFields.insert(key)
                    }
                }
            }
        }
        return ignoredFields
    }

    nonisolated func createVersionLocalization(versionID: String, locale: String) async throws -> AppStoreVersionLocalizationResource {
        let url = "\(baseURL)/appStoreVersionLocalizations"
        let body = VersionLocalizationCreateRequest(versionID: versionID, locale: locale)
        let response: JSONAPIResponse<AppStoreVersionLocalizationResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    nonisolated func createAppInfoLocalization(appInfoID: String, locale: String, name: String) async throws -> AppInfoLocalizationResource {
        let url = "\(baseURL)/appInfoLocalizations"
        let body = AppInfoLocalizationCreateRequest(appInfoID: appInfoID, locale: locale, name: name)
        let response: JSONAPIResponse<AppInfoLocalizationResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    // MARK: - App-level settings (JSON "app" section)

    /// Copyright, release type and scheduled date live on the version itself.
    nonisolated func patchVersion(versionID: String, attributes: [String: JSONValue]) async throws {
        let body = RawDataBody(data: ["type": .string("appStoreVersions"), "id": .string(versionID), "attributes": .object(attributes)])
        try await patchRequest(url: "\(baseURL)/appStoreVersions/\(versionID)", body: body)
    }

    /// `contentRightsDeclaration` is an attribute of the app record.
    nonisolated func patchApp(appID: String, attributes: [String: JSONValue]) async throws {
        let body = RawDataBody(data: ["type": .string("apps"), "id": .string(appID), "attributes": .object(attributes)])
        try await patchRequest(url: "\(baseURL)/apps/\(appID)", body: body)
    }

    /// Categories are relationships on the editable appInfo. An empty id clears the slot.
    nonisolated func patchAppInfoCategories(appInfoID: String, primary: String?, secondary: String?) async throws {
        func rel(_ id: String) -> JSONValue {
            id.isEmpty ? .object(["data": .null])
                : .object(["data": .object(["type": .string("appCategories"), "id": .string(id)])])
        }
        var relationships: [String: JSONValue] = [:]
        if let primary { relationships["primaryCategory"] = rel(primary) }
        if let secondary { relationships["secondaryCategory"] = rel(secondary) }
        guard !relationships.isEmpty else { return }
        let body = RawDataBody(data: ["type": .string("appInfos"), "id": .string(appInfoID), "relationships": .object(relationships)])
        try await patchRequest(url: "\(baseURL)/appInfos/\(appInfoID)", body: body)
    }

    /// Age rating answers. Apple creates the declaration with the appInfo, so this only updates it.
    /// Apple requires every question answered in one PATCH, so answers already saved in App Store
    /// Connect are sent along and the JSON only needs the ones being changed.
    nonisolated func patchAgeRating(appInfoID: String, attributes: [String: JSONValue]) async throws {
        let resp: JSONAPIResponse<LooseResource> = try await request(url: "\(baseURL)/appInfos/\(appInfoID)/ageRatingDeclaration")
        let id = resp.data.id
        // Retired questions that GET may still echo but PATCH rejects.
        let retired: Set<String> = ["gamblingAndContests", "seventeenPlus"]
        var merged: [String: JSONValue] = [:]
        for (key, value) in resp.data.attributes ?? [:] where value != .null && !retired.contains(key) {
            merged[key] = value
        }
        merged.merge(attributes) { _, imported in imported }
        let body = RawDataBody(data: ["type": .string("ageRatingDeclarations"), "id": .string(id), "attributes": .object(merged)])
        try await patchRequest(url: "\(baseURL)/ageRatingDeclarations/\(id)", body: body)
    }

    // MARK: - Screenshots

    nonisolated func fetchScreenshotSets(versionLocalizationID: String) async throws -> (sets: [AppScreenshotSetResource], screenshots: [AppScreenshotResource]) {
        let url = "\(baseURL)/appStoreVersionLocalizations/\(versionLocalizationID)/appScreenshotSets?include=appScreenshots&limit=50"
        let response: AppScreenshotSetsListResponse = try await request(url: url)
        return (response.data, response.included ?? [])
    }

    nonisolated func createScreenshotSet(versionLocalizationID: String, displayType: String) async throws -> AppScreenshotSetResource {
        let url = "\(baseURL)/appScreenshotSets"
        let body = AppScreenshotSetCreateRequest(versionLocalizationID: versionLocalizationID, displayType: displayType)
        let response: JSONAPIResponse<AppScreenshotSetResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    nonisolated func createScreenshotReservation(screenshotSetID: String, fileName: String, fileSize: Int) async throws -> AppScreenshotResource {
        let url = "\(baseURL)/appScreenshots"
        let body = AppScreenshotReservationRequest(screenshotSetID: screenshotSetID, fileName: fileName, fileSize: fileSize)
        let response: JSONAPIResponse<AppScreenshotResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    /// PUT each reserved chunk to Apple's asset CDN. Shared by screenshots and app previews.
    @concurrent nonisolated func uploadAssetChunks(operations: [AppScreenshotResource.UploadOperation], fileData: Data) async throws {
        for (index, op) in operations.enumerated() {
            guard let urlString = op.url,
                  let url = URL(string: urlString),
                  let method = op.method,
                  let offset = op.offset,
                  let length = op.length else {
                throw APIError.invalidResponse
            }
            let end = offset + length
            guard end <= fileData.count else {
                throw APIError.invalidResponse
            }
            let chunk = fileData.subdata(in: offset..<end)

            var request = URLRequest(url: url)
            request.httpMethod = method
            request.httpBody = chunk
            for header in op.requestHeaders ?? [] {
                if let name = header.name, let value = header.value {
                    request.setValue(value, forHTTPHeaderField: name)
                }
            }

            let (data, response) = try await dataWithRetry(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            logger.info("Upload chunk \(index + 1)/\(operations.count) \(method) -> \(status)")
            if !(200...299).contains(status) {
                let body = String(data: data, encoding: .utf8) ?? ""
                throw APIError.httpError(statusCode: status, body: body)
            }
        }
    }

    nonisolated func commitScreenshot(screenshotID: String, sourceChecksum: String) async throws {
        let url = "\(baseURL)/appScreenshots/\(screenshotID)"
        let body = AppScreenshotCommitRequest(screenshotID: screenshotID, checksum: sourceChecksum)
        try await patchRequest(url: url, body: body)
    }

    nonisolated func deleteScreenshot(screenshotID: String) async throws {
        let url = "\(baseURL)/appScreenshots/\(screenshotID)"
        try await deleteRequest(url: url)
    }

    nonisolated func deleteScreenshotSet(screenshotSetID: String) async throws {
        let url = "\(baseURL)/appScreenshotSets/\(screenshotSetID)"
        try await deleteRequest(url: url)
    }

    nonisolated func reorderScreenshots(screenshotSetID: String, orderedIDs: [String]) async throws {
        let url = "\(baseURL)/appScreenshotSets/\(screenshotSetID)/relationships/appScreenshots"
        let body = AppScreenshotReorderRequest(screenshotIDs: orderedIDs)
        try await patchRequest(url: url, body: body)
    }

    /// Fetch delivery-state info for many screenshots in one request. Capped at 200 IDs by ASC.
    nonisolated func fetchScreenshots(ids: [String]) async throws -> [AppScreenshotResource] {
        guard !ids.isEmpty else { return [] }
        let filter = ids.prefix(200).joined(separator: ",")
        let url = "\(baseURL)/appScreenshots?filter[id]=\(filter)&fields[appScreenshots]=assetDeliveryState,fileName,fileSize,uploaded,imageAsset,sourceFileChecksum&limit=200"
        let response: JSONAPIListResponse<AppScreenshotResource> = try await request(url: url)
        return response.data
    }

    // MARK: - App Previews

    nonisolated func fetchPreviewSets(versionLocalizationID: String) async throws -> (sets: [AppPreviewSetResource], previews: [AppPreviewResource]) {
        let url = "\(baseURL)/appStoreVersionLocalizations/\(versionLocalizationID)/appPreviewSets?include=appPreviews&limit=50"
        let response: AppPreviewSetsListResponse = try await request(url: url)
        return (response.data, response.included ?? [])
    }

    nonisolated func createPreviewSet(versionLocalizationID: String, previewType: String) async throws -> AppPreviewSetResource {
        let url = "\(baseURL)/appPreviewSets"
        let body = AppPreviewSetCreateRequest(versionLocalizationID: versionLocalizationID, previewType: previewType)
        let response: JSONAPIResponse<AppPreviewSetResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    nonisolated func createPreviewReservation(previewSetID: String, fileName: String, fileSize: Int, mimeType: String?) async throws -> AppPreviewResource {
        let url = "\(baseURL)/appPreviews"
        let body = AppPreviewReservationRequest(previewSetID: previewSetID, fileName: fileName, fileSize: fileSize, mimeType: mimeType)
        let response: JSONAPIResponse<AppPreviewResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    nonisolated func commitPreview(previewID: String, sourceChecksum: String) async throws {
        let url = "\(baseURL)/appPreviews/\(previewID)"
        let body = AppPreviewCommitRequest(previewID: previewID, checksum: sourceChecksum)
        try await patchRequest(url: url, body: body)
    }

    nonisolated func deletePreview(previewID: String) async throws {
        let url = "\(baseURL)/appPreviews/\(previewID)"
        try await deleteRequest(url: url)
    }

    nonisolated func deletePreviewSet(previewSetID: String) async throws {
        let url = "\(baseURL)/appPreviewSets/\(previewSetID)"
        try await deleteRequest(url: url)
    }

    nonisolated func reorderPreviews(previewSetID: String, orderedIDs: [String]) async throws {
        let url = "\(baseURL)/appPreviewSets/\(previewSetID)/relationships/appPreviews"
        let body = AppPreviewReorderRequest(previewIDs: orderedIDs)
        try await patchRequest(url: url, body: body)
    }

    // MARK: - Customer Reviews

    /// Fetch customer reviews for an app, newest first, following pagination up to `maxPages`
    /// (200 reviews per page). Developer responses arrive in the `included` array of each page.
    nonisolated func fetchCustomerReviews(appID: String, maxPages: Int = 25) async throws -> (reviews: [CustomerReviewResource], responses: [CustomerReviewResponseResource]) {
        // `response` MUST appear in fields[customerReviews]: JSON:API sparse fieldsets restrict
        // relationships as well as attributes, so omitting it drops the link to the developer reply.
        var nextURL: String? = "\(baseURL)/apps/\(appID)/customerReviews?include=response&sort=-createdDate&limit=200&fields[customerReviews]=rating,title,body,reviewerNickname,createdDate,territory,response&fields[customerReviewResponses]=responseBody,lastModifiedDate,state"
        var reviews: [CustomerReviewResource] = []
        var responses: [CustomerReviewResponseResource] = []
        var page = 0
        while let url = nextURL, page < maxPages {
            let response: CustomerReviewsPageResponse = try await request(url: url)
            reviews.append(contentsOf: response.data)
            if let included = response.included {
                responses.append(contentsOf: included)
            }
            nextURL = response.links?.next
            page += 1
        }
        return (reviews, responses)
    }

    /// Publish a developer response to a review. If the review already has a response, ASC rejects
    /// the create with 409 Conflict, or replaces it.
    nonisolated func createReviewResponse(reviewID: String, responseBody: String) async throws -> CustomerReviewResponseResource {
        let url = "\(baseURL)/customerReviewResponses"
        let body = CustomerReviewResponseCreateRequest(reviewID: reviewID, responseBody: responseBody)
        let response: JSONAPIResponse<CustomerReviewResponseResource> = try await postRequest(url: url, body: body)
        return response.data
    }

    nonisolated func deleteReviewResponse(responseID: String) async throws {
        let url = "\(baseURL)/customerReviewResponses/\(responseID)"
        try await deleteRequest(url: url)
    }


    // MARK: - Release

    /// GET a to-one resource that may not exist: Apple answers with `data: null` or a 404.
    nonisolated private func optionalResource(_ url: String) async throws -> LooseResource? {
        do {
            let response: LooseEnvelope = try await request(url: url)
            return response.data.first
        } catch APIError.httpError(statusCode: 404, _) {
            return nil
        }
    }

    private nonisolated static let buildFields = "fields[builds]=version,uploadedDate,processingState,expired,usesNonExemptEncryption,buildAudienceType"

    /// Builds uploaded for one marketing version, newest first.
    nonisolated func fetchBuilds(appID: String, platform: AppPlatform, versionString: String) async throws -> [ReleaseBuild] {
        let version = versionString.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: ".-_"))) ?? versionString
        let url = "\(baseURL)/builds?filter[app]=\(appID)&filter[preReleaseVersion.version]=\(version)&filter[preReleaseVersion.platform]=\(platform.rawValue)&sort=-uploadedDate&limit=50&\(Self.buildFields)"
        let response: LooseEnvelope = try await request(url: url)
        return response.data.map(ReleaseBuild.init)
    }

    nonisolated func fetchAttachedBuild(versionID: String) async throws -> ReleaseBuild? {
        try await optionalResource("\(baseURL)/appStoreVersions/\(versionID)/build?\(Self.buildFields)").map(ReleaseBuild.init)
    }

    nonisolated func attachBuild(versionID: String, buildID: String) async throws {
        try await patchRequest(url: "\(baseURL)/appStoreVersions/\(versionID)/relationships/build", body: ReleaseBody.attachBuild(buildID))
    }

    nonisolated func setExportCompliance(buildID: String, usesNonExemptEncryption: Bool) async throws {
        try await patchRequest(url: "\(baseURL)/builds/\(buildID)", body: ReleaseBody.exportCompliance(buildID, usesNonExemptEncryption))
    }

    /// The demo password is deliberately not requested; the check doesn't need it.
    nonisolated func fetchReviewDetail(versionID: String) async throws -> LooseResource? {
        try await optionalResource("\(baseURL)/appStoreVersions/\(versionID)/appStoreReviewDetail?fields[appStoreReviewDetails]=contactFirstName,contactLastName,contactPhone,contactEmail,demoAccountName,demoAccountRequired")
    }

    nonisolated func fetchContentRights(appID: String) async throws -> String? {
        try await optionalResource("\(baseURL)/apps/\(appID)?fields[apps]=contentRightsDeclaration")?.attr("contentRightsDeclaration")?.string
    }

    nonisolated func hasPrimaryCategory(appInfoID: String) async throws -> Bool {
        try await optionalResource("\(baseURL)/appInfos/\(appInfoID)/primaryCategory") != nil
    }

    // MARK: Review submissions

    /// Submissions that aren't finished, with the app version each one carries.
    nonisolated func fetchOpenReviewSubmissions(appID: String, platform: AppPlatform) async throws -> [LooseResource] {
        let states = "READY_FOR_REVIEW,WAITING_FOR_REVIEW,IN_REVIEW,UNRESOLVED_ISSUES,CANCELING,COMPLETING"
        let response: LooseEnvelope = try await request(url: "\(baseURL)/reviewSubmissions?filter[app]=\(appID)&filter[platform]=\(platform.rawValue)&filter[state]=\(states)&include=appStoreVersionForReview&limit=50")
        return response.data
    }

    nonisolated func fetchReviewSubmissionItems(submissionID: String) async throws -> [LooseResource] {
        let response: LooseEnvelope = try await request(url: "\(baseURL)/reviewSubmissions/\(submissionID)/items?include=appStoreVersion&limit=200")
        return response.data
    }

    nonisolated func createReviewSubmission(appID: String, platform: AppPlatform) async throws -> String {
        let response: JSONAPIResponse<RelationshipID> = try await postRequest(url: "\(baseURL)/reviewSubmissions", body: ReleaseBody.createSubmission(appID: appID, platform: platform))
        return response.data.id
    }

    nonisolated func addVersionToSubmission(submissionID: String, versionID: String) async throws -> String {
        let response: JSONAPIResponse<RelationshipID> = try await postRequest(url: "\(baseURL)/reviewSubmissionItems", body: ReleaseBody.addItem(submissionID: submissionID, versionID: versionID))
        return response.data.id
    }

    nonisolated func removeSubmissionItem(id: String) async throws {
        try await deleteRequest(url: "\(baseURL)/reviewSubmissionItems/\(id)")
    }

    nonisolated func submitReviewSubmission(id: String) async throws {
        try await patchRequest(url: "\(baseURL)/reviewSubmissions/\(id)", body: ReleaseBody.updateSubmission(id, "submitted"))
    }

    nonisolated func cancelReviewSubmission(id: String) async throws {
        try await patchRequest(url: "\(baseURL)/reviewSubmissions/\(id)", body: ReleaseBody.updateSubmission(id, "canceled"))
    }

    // MARK: Going live

    /// Publishes an approved version. Apple offers no way to take this back.
    nonisolated func releaseVersion(versionID: String) async throws {
        let _: JSONAPIResponse<RelationshipID> = try await postRequest(url: "\(baseURL)/appStoreVersionReleaseRequests", body: ReleaseBody.release(versionID: versionID))
    }

    nonisolated func fetchPhasedRelease(versionID: String) async throws -> LooseResource? {
        try await optionalResource("\(baseURL)/appStoreVersions/\(versionID)/appStoreVersionPhasedRelease")
    }

    nonisolated func createPhasedRelease(versionID: String) async throws {
        let _: JSONAPIResponse<RelationshipID> = try await postRequest(url: "\(baseURL)/appStoreVersionPhasedReleases", body: ReleaseBody.createPhasedRelease(versionID: versionID))
    }

    /// `state`: `ACTIVE`, `PAUSED`, or `COMPLETE` to give the update to everyone at once.
    nonisolated func setPhasedRelease(id: String, state: String) async throws {
        try await patchRequest(url: "\(baseURL)/appStoreVersionPhasedReleases/\(id)", body: ReleaseBody.setPhasedRelease(id: id, state: state))
    }

    nonisolated func deletePhasedRelease(id: String) async throws {
        try await deleteRequest(url: "\(baseURL)/appStoreVersionPhasedReleases/\(id)")
    }

    // MARK: - Private

    // The request helpers and chunk uploads are `@concurrent`: the target defaults to MainActor
    // isolation with approachable concurrency, where plain `nonisolated async` runs on the caller's
    // actor — JSON coding and multi-MB chunk copies would otherwise happen on the main thread.

    nonisolated private func makeToken() throws -> String {
        try JWTService.generateToken(
            keyID: credentials.keyID,
            issuerID: credentials.issuerID,
            privateKeyPEM: credentials.privateKey
        )
    }

    // MARK: - Asset Library (live, but not in Apple's published OpenAPI spec)

    /// The app's library resource. Its id scopes the image/video collections below.
    nonisolated func fetchAssetLibrary(appID: String) async throws -> LooseResource? {
        let response: LooseEnvelope = try await request(url: "\(baseURL)/apps/\(appID)/assetLibrary")
        return response.data.first
    }

    /// Every image or video in a library, following `links.next` until exhausted.
    nonisolated func fetchAssetLibraryMedia(libraryID: String, kind: AssetMediaKind) async throws -> [LooseResource] {
        let collection = kind == .image ? "images" : "videos"
        var next: String? = "\(baseURL)/appAssetLibraries/\(libraryID)/\(collection)?limit=200"
        var all: [LooseResource] = []
        while let url = next {
            let page: LooseEnvelope = try await request(url: url)
            all += page.data
            next = page.next
        }
        return all
    }

    /// Where an asset is currently used (placement type + target).
    nonisolated func fetchAssetPlacements(assetID: String, kind: AssetMediaKind) async throws -> [LooseResource] {
        let resource = kind == .image ? "appAssetLibraryImages" : "appAssetLibraryVideos"
        let response: LooseEnvelope = try await request(url: "\(baseURL)/\(resource)/\(assetID)/placements?limit=200")
        return response.data
    }

    /// Apple's accepted sizes, aspect ratios and placement compatibility.
    nonisolated func fetchAssetLibrarySpecs() async throws -> [LooseResource] {
        let response: LooseEnvelope = try await request(url: "\(baseURL)/appAssetLibraryRefData")
        return response.data
    }

    // MARK: - Asset Library uploads & placements

    /// Reserve an image or video in the library; the response carries the upload operations.
    nonisolated func reserveAssetLibraryMedia(kind: HeaderMediaKind, libraryID: String, fileName: String, fileSize: Int, previewFrameTimeCode: String?) async throws -> AssetLibraryMediaReservation.Resource {
        let resource = kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages"
        let body = AssetLibraryMediaCreateRequest(kind: kind, libraryID: libraryID, fileName: fileName, fileSize: fileSize, previewFrameTimeCode: previewFrameTimeCode)
        let response: AssetLibraryMediaReservation = try await postRequest(url: "\(baseURL)/\(resource)", body: body)
        return response.data
    }

    nonisolated func commitAssetLibraryMedia(kind: HeaderMediaKind, id: String) async throws {
        let resource = kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages"
        try await patchRequest(url: "\(baseURL)/\(resource)/\(id)", body: AssetLibraryMediaCommitRequest(kind: kind, id: id))
    }

    nonisolated func fetchAssetLibraryMediaItem(kind: HeaderMediaKind, id: String) async throws -> LooseResource? {
        let resource = kind == .video ? "appAssetLibraryVideos" : "appAssetLibraryImages"
        let response: LooseEnvelope = try await request(url: "\(baseURL)/\(resource)/\(id)")
        return response.data.first
    }

    /// Removes an image or video from the library. Apple may refuse while it's still placed somewhere.
    nonisolated func deleteAssetLibraryMedia(kind: AssetMediaKind, id: String) async throws {
        let resource = kind == .image ? "appAssetLibraryImages" : "appAssetLibraryVideos"
        try await deleteRequest(url: "\(baseURL)/\(resource)/\(id)")
    }

    /// Placements of one type on a version localization, with the placed image/video included.
    nonisolated func fetchLocalizationPlacements(versionLocalizationID: String, placementType: String) async throws -> LooseEnvelope {
        try await request(url: "\(baseURL)/appStoreVersionLocalizations/\(versionLocalizationID)/placements?filter[placementType]=\(placementType)&include=image,video&limit=50")
    }

    nonisolated func createPlacement(placementType: String, versionLocalizationID: String, kind: HeaderMediaKind, mediaID: String) async throws {
        let body = AssetLibraryPlacementCreateRequest(placementType: placementType, versionLocalizationID: versionLocalizationID, kind: kind, mediaID: mediaID)
        let _: LooseEnvelope = try await postRequest(url: "\(baseURL)/appAssetLibraryPlacements", body: body)
    }

    nonisolated func deletePlacement(id: String) async throws {
        try await deleteRequest(url: "\(baseURL)/appAssetLibraryPlacements/\(id)")
    }

    @concurrent nonisolated private func request<T: Decodable>(url urlString: String) async throws -> sending T {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL
        }
        logger.info("GET \(urlString)")
        let token = try makeToken()
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, response) = try await dataWithRetry(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        logger.info("GET \(urlString) -> \(status)")
        try validateResponse(response, data: data)

        let decoder = JSONDecoder()
        return try decoder.decode(T.self, from: data)
    }

    @concurrent nonisolated private func postRequest<B: Encodable, T: Decodable>(url urlString: String, body: B) async throws -> sending T {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL
        }
        let bodyData = try JSONEncoder().encode(body)
        logger.info("POST \(urlString) body=\(String(data: bodyData, encoding: .utf8) ?? "")")
        let token = try makeToken()
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await dataWithRetry(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 300 {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            logger.error("POST \(urlString) -> \(status) \(responseBody)")
        } else {
            logger.info("POST \(urlString) -> \(status)")
        }
        try validateResponse(response, data: data)

        let decoder = JSONDecoder()
        return try decoder.decode(T.self, from: data)
    }

    @concurrent nonisolated private func patchRequestReturningData<B: Encodable>(url urlString: String, body: B) async throws -> Data {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL
        }
        let bodyData = try JSONEncoder().encode(body)
        logger.info("PATCH \(urlString) body=\(String(data: bodyData, encoding: .utf8) ?? "")")
        let token = try makeToken()
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await dataWithRetry(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 300 {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            logger.error("PATCH \(urlString) -> \(status) \(responseBody)")
        } else {
            logger.info("PATCH \(urlString) -> \(status)")
        }
        try validateResponse(response, data: data)
        return data
    }

    @concurrent nonisolated private func patchRequest<B: Encodable>(url urlString: String, body: B) async throws {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL
        }
        let bodyData = try JSONEncoder().encode(body)
        logger.info("PATCH \(urlString) body=\(String(data: bodyData, encoding: .utf8) ?? "")")
        let token = try makeToken()
        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

        let (data, response) = try await dataWithRetry(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 300 {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            logger.error("PATCH \(urlString) -> \(status) \(responseBody)")
        } else {
            logger.info("PATCH \(urlString) -> \(status)")
        }
        try validateResponse(response, data: data)
    }

    /// DELETE is idempotent: 404 is treated as success (resource already gone), no log noise, no throw.
    @concurrent nonisolated private func deleteRequest(url urlString: String) async throws {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidURL
        }
        let token = try makeToken()
        var request = URLRequest(url: url)
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await dataWithRetry(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 404 {
            logger.info("DELETE \(urlString) -> 404 (already gone)")
            return
        }
        if status >= 300 {
            let responseBody = String(data: data, encoding: .utf8) ?? ""
            logger.error("DELETE \(urlString) -> \(status) \(responseBody)")
        } else {
            logger.info("DELETE \(urlString) -> \(status)")
        }
        try validateResponse(response, data: data)
    }

    nonisolated private func validateResponse(_ response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw APIError.httpError(statusCode: http.statusCode, body: body)
        }
    }
}

enum APIError: Error, LocalizedError {
    case invalidURL
    case invalidResponse
    case httpError(statusCode: Int, body: String)

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Invalid URL"
        case .invalidResponse: return "Invalid response"
        case .httpError(let code, let body):
            return "HTTP \(code): \(body.prefix(200))"
        }
    }
}
