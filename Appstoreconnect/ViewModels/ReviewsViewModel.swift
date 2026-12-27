import Foundation

// MARK: - Domain Models

/// A customer review flattened with its developer response for display.
struct Review: Identifiable, Sendable {
    let id: String
    let rating: Int
    let title: String
    let body: String
    let reviewerNickname: String
    let createdDate: Date?
    let territory: String          // ISO 3166-1 alpha-3, e.g. "USA"
    let regionCode: String         // ISO 3166-1 alpha-2, e.g. "US"
    var developerResponse: String?
    var responseID: String?        // id of the existing developer response, if any
}

/// Aggregated ratings for one country — total ratings (incl. silent star-only ratings,
/// from the iTunes storefront) plus how many of those carry a written review.
struct CountryRatings: Identifiable, Sendable {
    var id: String { regionCode }
    let regionCode: String         // alpha-2, uppercase
    let totalRatings: Int
    let averageRating: Double
    let writtenReviewCount: Int
}

/// A point-in-time snapshot of total ratings per country, persisted so we can detect
/// how many new ratings arrived since the user last opened this app.
struct RatingsSnapshot: Codable, Sendable {
    let capturedAt: Date
    let total: Int
    let perCountry: [String: Int]  // alpha-2 region code -> total ratings
    /// Average per region, so the stars of new ratings can be inferred from how the average moved.
    /// Optional because snapshots saved by older builds don't have it.
    var perCountryAverage: [String: Double]? = nil
    /// Regions whose lookup failed with no earlier figure to fall back on. Not the same as zero
    /// ratings, so they're left out of any comparison.
    var unknownRegions: [String]? = nil
}

/// Day-anchored star breakdown for one storefront, persisted so the gain per star can be
/// shown for new ratings. Same rolling rule as `ReviewTrackingState`.
struct HistogramTracking: Codable, Sendable {
    let latest: [Int]
    let latestAt: Date
    let anchor: [Int]
    let anchorAt: Date
}

/// Persisted tracking state for an app's ratings. `anchor` is the baseline the "new ratings"
/// banner counts from — it only rolls forward when a new calendar day begins (to whatever the
/// totals were at the end of the previous active day), so the banner reads "since yesterday"
/// and stays stable all day instead of resetting every time the app is opened.
struct ReviewTrackingState: Codable, Sendable {
    let latest: RatingsSnapshot   // totals at the most recent load
    let anchor: RatingsSnapshot   // baseline for today's "new" count
}

/// One country's gain in ratings since the last snapshot.
struct CountryDelta: Identifiable, Sendable {
    var id: String { regionCode }
    let regionCode: String
    let delta: Int
    /// Sum of the stars the new ratings gave, inferred from the change in average.
    /// nil when there's no baseline average to compare with.
    var starSum: Int? = nil
}

/// New-rating activity computed by diffing the current totals against the last snapshot.
struct NewFeedbackSummary: Sendable {
    let since: Date
    let totalDelta: Int
    let perCountry: [CountryDelta]  // only countries that gained, sorted by gain desc
}

/// New ratings detected in one country between two loads. Apple doesn't expose rating-only
/// entries, so these are reconstructed from how the country's count and average moved.
struct RatingEvent: Codable, Identifiable, Sendable {
    var id = UUID()
    let regionCode: String
    let detectedAt: Date
    /// When the previous load happened — the rating arrived somewhere in between.
    let previousLoadAt: Date
    let count: Int
    /// Exact stars ordered [5★…1★] when only one combination fits; nil if ambiguous or unknown.
    let stars: [Int]?
    /// Average of the new ratings, when the previous load stored an average to compare with.
    let average: Double?
    /// Written reviews from this country created in the same window (they count as ratings too).
    let writtenCount: Int
}

/// Date windows for filtering the written-reviews list.
enum ReviewDateFilter: String, CaseIterable, Identifiable, Sendable {
    case all, day, week, month
    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "All time"
        case .day: return "Last 24h"
        case .week: return "Last 7 days"
        case .month: return "Last 30 days"
        }
    }

    /// Reviews created on or after this date pass the filter; nil means no cutoff.
    var cutoff: Date? {
        switch self {
        case .all: return nil
        case .day: return Date().addingTimeInterval(-24 * 3600)
        case .week: return Date().addingTimeInterval(-7 * 24 * 3600)
        case .month: return Date().addingTimeInterval(-30 * 24 * 3600)
        }
    }
}

/// Ordering for the written-reviews list.
enum ReviewSortOrder: String, CaseIterable, Identifiable, Sendable {
    case newest, oldest, highest, lowest
    var id: String { rawValue }

    var label: String {
        switch self {
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        case .highest: return "Highest rated"
        case .lowest: return "Lowest rated"
        }
    }
}

// MARK: - ViewModel

@Observable
final class ReviewsViewModel {
    private let api: AppStoreConnectAPI
    private let appID: String
    private let bundleID: String

    var isLoading = false
    var errorMessage: String?
    var hasLoaded = false

    private(set) var reviews: [Review] = []
    private(set) var countries: [CountryRatings] = []

    /// New ratings that arrived since the start of the current day (nil until computed,
    /// or when there's no prior baseline / no growth to report).
    private(set) var newFeedback: NewFeedbackSummary?

    /// Active date window for the written-reviews list.
    var selectedDateFilter: ReviewDateFilter = .all

    /// Per-country star breakdown, fetched lazily on selection. Order: [5★, 4★, 3★, 2★, 1★].
    private(set) var histograms: [String: [Int]] = [:]
    private(set) var loadingHistogramRegion: String?
    /// Ratings gained per star since today's baseline, from diffing persisted histograms. [5★…1★].
    private(set) var histogramGains: [String: [Int]] = [:]
    private var isPrefetchingHistograms = false

    /// Every detected batch of new ratings, newest first. Persisted per app.
    private(set) var ratingEvents: [RatingEvent] = []
    private var trackID: Int?

    /// nil = "All". Otherwise an alpha-2 region code.
    var selectedRegion: String?

    private static let dateParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let dateParserNoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init(credentials: ProfileCredentials, appID: String, bundleID: String) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
        self.bundleID = bundleID
    }

    /// When true, only show reviews that don't yet have a developer response.
    var needsReplyOnly = false

    /// Show only reviews with this many stars (nil = any rating).
    var starFilter: Int?

    /// Free-text match against title, body, nickname and developer response.
    var searchText = ""

    var sortOrder: ReviewSortOrder = .newest

    /// True when any list filter beyond the country selection is narrowing the results.
    var hasActiveFilters: Bool {
        selectedDateFilter != .all || starFilter != nil || needsReplyOnly
            || !searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func clearListFilters() {
        selectedDateFilter = .all
        starFilter = nil
        needsReplyOnly = false
        searchText = ""
    }

    /// Reviews in the selected country only — the basis for the overview card.
    private var regionReviews: [Review] {
        guard let region = selectedRegion else { return reviews }
        return reviews.filter { $0.regionCode == region }
    }

    /// Country + date + search filters, before the star filter — drives the per-star counts.
    private var baseScopedReviews: [Review] {
        var result = regionReviews
        if let cutoff = selectedDateFilter.cutoff {
            result = result.filter { ($0.createdDate ?? .distantPast) >= cutoff }
        }
        let query = searchText.trimmingCharacters(in: .whitespaces)
        if !query.isEmpty {
            result = result.filter {
                $0.title.localizedCaseInsensitiveContains(query)
                    || $0.body.localizedCaseInsensitiveContains(query)
                    || $0.reviewerNickname.localizedCaseInsensitiveContains(query)
                    || ($0.developerResponse?.localizedCaseInsensitiveContains(query) ?? false)
            }
        }
        return result
    }

    /// Reviews narrowed by every filter except the needs-reply toggle.
    private var scopedReviews: [Review] {
        guard let starFilter else { return baseScopedReviews }
        return baseScopedReviews.filter { $0.rating == starFilter }
    }

    var filteredReviews: [Review] {
        let result = needsReplyOnly ? scopedReviews.filter { $0.developerResponse == nil } : scopedReviews
        switch sortOrder {
        case .newest: return result.sorted { ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        case .oldest: return result.sorted { ($0.createdDate ?? .distantPast) < ($1.createdDate ?? .distantPast) }
        case .highest: return result.sorted { $0.rating != $1.rating ? $0.rating > $1.rating : ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        case .lowest: return result.sorted { $0.rating != $1.rating ? $0.rating < $1.rating : ($0.createdDate ?? .distantPast) > ($1.createdDate ?? .distantPast) }
        }
    }

    /// How many in-scope reviews still need a reply — drives the toggle's badge.
    var needsReplyCount: Int {
        scopedReviews.lazy.filter { $0.developerResponse == nil }.count
    }

    /// Unanswered reviews in the selected country, ignoring list filters — shown on the overview card.
    var regionNeedsReplyCount: Int {
        regionReviews.lazy.filter { $0.developerResponse == nil }.count
    }

    /// Written reviews per star within the current scope, ordered [5★, 4★, 3★, 2★, 1★].
    var writtenStarCounts: [Int] {
        var counts = [0, 0, 0, 0, 0]
        for review in baseScopedReviews where (1...5).contains(review.rating) {
            counts[5 - review.rating] += 1
        }
        return counts
    }

    /// Ratings gained in a country since today's baseline, if any.
    func newRatings(for region: String) -> Int? {
        newFeedback?.perCountry.first { $0.regionCode == region }?.delta
    }

    /// Detected new ratings in the current scope (one country, or all), newest first.
    var scopedRatingEvents: [RatingEvent] {
        guard let selectedRegion else { return ratingEvents }
        return ratingEvents.filter { $0.regionCode == selectedRegion }
    }

    /// Which stars the new ratings in a region gave, ordered [5★…1★], when it can be determined:
    /// exactly from the star breakdown diff, or from the average shift when that leaves one answer.
    func newStarCounts(for region: String) -> [Int]? {
        guard let delta = newFeedback?.perCountry.first(where: { $0.regionCode == region }) else { return nil }
        if let gains = histogramGains[region], gains.reduce(0, +) == delta.delta { return gains }
        guard let sum = delta.starSum else { return nil }
        return Self.uniqueStars(count: delta.delta, sum: sum)
    }

    /// Average of the new ratings in a region (from the average shift), for when the exact stars are ambiguous.
    func newRatingsAverage(for region: String) -> Double? {
        guard let delta = newFeedback?.perCountry.first(where: { $0.regionCode == region }),
              let sum = delta.starSum, delta.delta > 0 else { return nil }
        let average = Double(sum) / Double(delta.delta)
        return (1...5).contains(Int(average.rounded())) ? average : nil
    }

    /// New-rating stars across every country, if each country's stars are known.
    var newStarCountsAllCountries: [Int]? {
        guard let summary = newFeedback, !summary.perCountry.isEmpty else { return nil }
        var total = [0, 0, 0, 0, 0]
        for delta in summary.perCountry {
            guard let counts = newStarCounts(for: delta.regionCode) else { return nil }
            for i in 0..<5 { total[i] += counts[i] }
        }
        return total
    }

    /// `count` ratings summing to `sum` stars, if only one combination is possible
    /// (any single rating, or all-5★ / all-1★ and similar extremes).
    static func uniqueStars(count: Int, sum: Int) -> [Int]? {
        guard count > 0, (count...count * 5).contains(sum) else { return nil }
        if count == 1 { return (0..<5).map { 5 - $0 == sum ? 1 : 0 } }
        if sum == count * 5 { return [count, 0, 0, 0, 0] }
        if sum == count * 5 - 1 { return [count - 1, 1, 0, 0, 0] }
        if sum == count { return [0, 0, 0, 0, count] }
        if sum == count + 1 { return [0, 0, 0, 1, count - 1] }
        return nil
    }

    /// Total ratings across every country (written + silent).
    var totalRatings: Int { countries.reduce(0) { $0 + $1.totalRatings } }

    /// Written reviews only — the ones we can actually display as rows.
    var writtenReviewCount: Int { reviews.count }

    /// Ratings-weighted average across all countries, matching the App Store storefront figure.
    var overallAverage: Double {
        let total = totalRatings
        guard total > 0 else { return 0 }
        let weighted = countries.reduce(0.0) { $0 + $1.averageRating * Double($1.totalRatings) }
        return weighted / Double(total)
    }

    /// The aggregate for the currently selected country (nil when "All").
    var selectedCountry: CountryRatings? {
        guard let region = selectedRegion else { return nil }
        return countries.first { $0.regionCode == region }
    }

    func loadIfNeeded() async {
        guard !hasLoaded else { return }
        await load()
    }

    func load() async {
        isLoading = true
        errorMessage = nil

        // Per-country rating totals (includes silent star-only ratings) come from the iTunes
        // storefronts; written reviews come from App Store Connect. Fetch both concurrently.
        async let aggregatesTask = fetchCountryAggregates()

        var reviewsError: Error?
        do {
            let (rawReviews, rawResponses) = try await api.fetchCustomerReviews(appID: appID)

            var responseByID: [String: String] = [:]
            for response in rawResponses {
                if let body = response.attributes.responseBody, !body.isEmpty {
                    responseByID[response.id] = body
                }
            }

            reviews = rawReviews.map { resource in
                let territory = resource.attributes.territory ?? ""
                let responseID = resource.relationships?.response?.data?.id
                let responseBody = responseID.flatMap { responseByID[$0] }
                return Review(
                    id: resource.id,
                    rating: resource.attributes.rating ?? 0,
                    title: resource.attributes.title ?? "",
                    body: resource.attributes.body ?? "",
                    reviewerNickname: resource.attributes.reviewerNickname ?? "Anonymous",
                    createdDate: Self.parseDate(resource.attributes.createdDate),
                    territory: territory,
                    regionCode: TerritoryHelper.regionCode(for: territory) ?? territory.uppercased(),
                    developerResponse: (responseBody?.isEmpty == false) ? responseBody : nil,
                    responseID: responseID
                )
            }
        } catch {
            reviews = []
            reviewsError = error
        }

        let (fetched, failedRegions, trackID) = await aggregatesTask

        // Leaving the tab mid-load cancels the view's .task; don't record a half-finished load
        // as complete, so loadIfNeeded() retries when the tab is shown again.
        if Task.isCancelled {
            isLoading = false
            return
        }
        self.trackID = trackID ?? self.trackID

        // A lookup that failed says nothing about the ratings: keep that country's last known figure.
        var aggregates = fetched
        var unknownRegions: Set<String> = []
        let last = Self.loadState(appID: appID)?.latest
        for region in failedRegions {
            if let count = last?.perCountry[region] {
                aggregates[region] = (count, last?.perCountryAverage?[region] ?? 0)
            } else {
                unknownRegions.insert(region)
            }
        }
        // Nothing could be read at all: show the error rather than old figures as if they were current.
        if reviewsError != nil, fetched.isEmpty, !failedRegions.isEmpty { aggregates = [:] }
        countries = Self.buildCountries(reviews: reviews, aggregates: aggregates)

        // Detect new ratings since the start of today and persist updated tracking state.
        if !countries.isEmpty {
            updateNewFeedback(current: Self.makeSnapshot(from: countries, unknownRegions: unknownRegions))
        }
        Task { await prefetchHistograms() }

        // Only surface an error if we ended up with nothing to show at all.
        if countries.isEmpty, let reviewsError {
            errorMessage = reviewsError.localizedDescription
        }
        hasLoaded = true
        isLoading = false
    }

    // MARK: - Developer responses

    /// Publish or replace the developer response for a review. Returns nil on success, or a
    /// human-readable error message. Updates the local review in place so the reply shows at once.
    @discardableResult
    func submitResponse(reviewID: String, text: String) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "The response can't be empty." }

        let existing = reviews.first { $0.id == reviewID }
        do {
            let created: CustomerReviewResponseResource
            if let existingID = existing?.responseID {
                do {
                    created = try await api.createReviewResponse(reviewID: reviewID, responseBody: trimmed)
                } catch let APIError.httpError(statusCode, _) where statusCode == 409 {
                    // Not replaced in one step, so the published reply has to go first.
                    return await replaceResponse(existingID, oldText: existing?.developerResponse, with: trimmed, reviewID: reviewID)
                }
            } else {
                do {
                    created = try await api.createReviewResponse(reviewID: reviewID, responseBody: trimmed)
                } catch let APIError.httpError(statusCode, _) where statusCode == 409 {
                    return "This review already has a response. Reload, then edit it."
                }
            }
            updateReview(reviewID: reviewID) {
                $0.developerResponse = trimmed
                $0.responseID = created.id
            }
            return nil
        } catch {
            return Self.friendlyError(error)
        }
    }

    /// Deletes the published reply, then publishes `text`. If that fails, puts the old reply back.
    /// The local review always ends up showing what is really published.
    private func replaceResponse(_ oldID: String, oldText: String?, with text: String, reviewID: String) async -> String? {
        do {
            try await api.deleteReviewResponse(responseID: oldID)
        } catch {
            return Self.friendlyError(error)
        }
        do {
            let created = try await api.createReviewResponse(reviewID: reviewID, responseBody: text)
            updateReview(reviewID: reviewID) {
                $0.developerResponse = text
                $0.responseID = created.id
            }
            return nil
        } catch {
            let reason = Self.friendlyError(error)
            if let oldText, let restored = try? await api.createReviewResponse(reviewID: reviewID, responseBody: oldText) {
                updateReview(reviewID: reviewID) { $0.responseID = restored.id }
                return "\(reason) Your previous reply was put back."
            }
            updateReview(reviewID: reviewID) {
                $0.developerResponse = nil
                $0.responseID = nil
            }
            return "\(reason) The previous reply is no longer published, so this review has no reply now. Try again."
                + (oldText.map { " It said: \($0)" } ?? "")
        }
    }

    /// Remove the developer response for a review. Returns nil on success, or an error message.
    @discardableResult
    func deleteResponse(reviewID: String) async -> String? {
        guard let existingID = reviews.first(where: { $0.id == reviewID })?.responseID else { return nil }
        do {
            try await api.deleteReviewResponse(responseID: existingID)
            updateReview(reviewID: reviewID) {
                $0.developerResponse = nil
                $0.responseID = nil
            }
            return nil
        } catch {
            return Self.friendlyError(error)
        }
    }

    private func updateReview(reviewID: String, _ mutate: (inout Review) -> Void) {
        guard let idx = reviews.firstIndex(where: { $0.id == reviewID }) else { return }
        mutate(&reviews[idx])
    }

    private static func friendlyError(_ error: Error) -> String {
        if case let APIError.httpError(statusCode, body) = error {
            if statusCode == 403 {
                return "This API key isn't allowed to respond to reviews — it needs an Admin, App Manager, Developer, or Marketing role."
            }
            return "Couldn't save the response (HTTP \(statusCode)). \(body.prefix(160))"
        }
        return error.localizedDescription
    }

    // MARK: - New-feedback detection

    private static func makeSnapshot(from countries: [CountryRatings], unknownRegions: Set<String>) -> RatingsSnapshot {
        var perCountry: [String: Int] = [:]
        var averages: [String: Double] = [:]
        var total = 0
        for country in countries where !unknownRegions.contains(country.regionCode) {
            perCountry[country.regionCode] = country.totalRatings
            averages[country.regionCode] = country.averageRating
            total += country.totalRatings
        }
        return RatingsSnapshot(capturedAt: Date(), total: total, perCountry: perCountry, perCountryAverage: averages, unknownRegions: unknownRegions.sorted())
    }

    /// Roll the day-anchored baseline if we've crossed into a new day, diff the current totals
    /// against it to surface today's new ratings, then persist the updated state.
    private func updateNewFeedback(current: RatingsSnapshot) {
        let saved = Self.loadState(appID: appID)

        let anchor: RatingsSnapshot
        if let saved {
            // Already loaded today → keep counting from the same baseline. First load of the day → the
            // baseline becomes wherever we ended the previous active day, so "new" means
            // new-since-yesterday. The baseline's own date is always an earlier day, so it can't tell.
            anchor = Calendar.current.isDate(saved.latest.capturedAt, inSameDayAs: current.capturedAt)
                ? saved.anchor
                : saved.latest
        } else {
            anchor = current  // first time tracking this app — nothing is "new" yet
        }

        newFeedback = Self.computeNewFeedback(current: current, baseline: anchor)
        Self.saveState(ReviewTrackingState(latest: current, anchor: anchor), appID: appID)
        recordRatingEvents(current: current, previous: saved?.latest, anchor: anchor)
    }

    /// Log what arrived since the previous load (not since today's anchor), so each rating is
    /// recorded once with the time window it showed up in. Today's gains that no logged event
    /// covers (e.g. they arrived before this log existed) are added against the anchor, so every
    /// "+N" badge has a matching row.
    private func recordRatingEvents(current: RatingsSnapshot, previous: RatingsSnapshot?, anchor: RatingsSnapshot) {
        var events = Self.loadEvents(appID: appID)
        if let previous, let diff = Self.computeNewFeedback(current: current, baseline: previous) {
            for delta in diff.perCountry {
                events.append(makeEvent(delta, current: current, since: previous.capturedAt))
            }
        }
        if let today = Self.computeNewFeedback(current: current, baseline: anchor) {
            for delta in today.perCountry {
                let logged = events
                    .filter { $0.regionCode == delta.regionCode && $0.detectedAt > anchor.capturedAt }
                    .reduce(0) { $0 + $1.count }
                let missing = delta.delta - logged
                guard missing > 0 else { continue }
                // The star sum is only attributable when none of today's gain was logged separately.
                let partial = CountryDelta(
                    regionCode: delta.regionCode,
                    delta: missing,
                    starSum: logged == 0 ? delta.starSum : nil
                )
                events.append(makeEvent(partial, current: current, since: anchor.capturedAt))
            }
        }
        events.sort { $0.detectedAt > $1.detectedAt }
        if events.count > 300 { events.removeLast(events.count - 300) }
        ratingEvents = events
        if let data = try? JSONEncoder().encode(events) {
            UserDefaults.standard.set(data, forKey: "ratingEvents_\(appID)")
        }
    }

    private func makeEvent(_ delta: CountryDelta, current: RatingsSnapshot, since: Date) -> RatingEvent {
        let written = reviews.filter {
            $0.regionCode == delta.regionCode && ($0.createdDate ?? .distantPast) > since
        }.count
        let average = delta.starSum.map { Double($0) / Double(delta.delta) }
        return RatingEvent(
            regionCode: delta.regionCode,
            detectedAt: current.capturedAt,
            previousLoadAt: since,
            count: delta.delta,
            stars: delta.starSum.flatMap { Self.uniqueStars(count: delta.delta, sum: $0) },
            average: average.flatMap { (1.0...5.0).contains($0) ? $0 : nil },
            writtenCount: written
        )
    }

    private static func loadEvents(appID: String) -> [RatingEvent] {
        guard let data = UserDefaults.standard.data(forKey: "ratingEvents_\(appID)") else { return [] }
        return (try? JSONDecoder().decode([RatingEvent].self, from: data)) ?? []
    }

    private static func computeNewFeedback(
        current: RatingsSnapshot,
        baseline: RatingsSnapshot
    ) -> NewFeedbackSummary? {
        let unknown = Set(baseline.unknownRegions ?? []).union(current.unknownRegions ?? [])
        func total(_ snapshot: RatingsSnapshot) -> Int {
            snapshot.perCountry.reduce(0) { unknown.contains($1.key) ? $0 : $0 + $1.value }
        }
        let totalDelta = total(current) - total(baseline)
        guard totalDelta > 0 else { return nil }

        let deltas = current.perCountry.compactMap { region, count -> CountryDelta? in
            guard !unknown.contains(region) else { return nil }
            let oldCount = baseline.perCountry[region] ?? 0
            let gain = count - oldCount
            guard gain > 0 else { return nil }
            // iTunes reports averages to 5 decimals, so average × count recovers the star total exactly.
            var starSum: Int?
            if let newAverage = current.perCountryAverage?[region],
               let oldAverage = oldCount == 0 ? 0 : baseline.perCountryAverage?[region] {
                starSum = Int((newAverage * Double(count) - oldAverage * Double(oldCount)).rounded())
            }
            return CountryDelta(regionCode: region, delta: gain, starSum: starSum)
        }
        .sorted { $0.delta != $1.delta ? $0.delta > $1.delta : $0.regionCode < $1.regionCode }

        return NewFeedbackSummary(since: baseline.capturedAt, totalDelta: totalDelta, perCountry: deltas)
    }

    private static func stateKey(appID: String) -> String { "ratingsTracking_\(appID)" }

    private static func loadState(appID: String) -> ReviewTrackingState? {
        guard let data = UserDefaults.standard.data(forKey: stateKey(appID: appID)) else { return nil }
        return try? JSONDecoder().decode(ReviewTrackingState.self, from: data)
    }

    private static func saveState(_ state: ReviewTrackingState, appID: String) {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: stateKey(appID: appID))
    }

    // MARK: - Country aggregation

    private static func buildCountries(
        reviews: [Review],
        aggregates: [String: (count: Int, avg: Double)]
    ) -> [CountryRatings] {
        // Written-review stats per region, used as a fallback when iTunes has no figure.
        var writtenCount: [String: Int] = [:]
        var writtenRatingSum: [String: Int] = [:]
        for review in reviews where !review.regionCode.isEmpty {
            writtenCount[review.regionCode, default: 0] += 1
            writtenRatingSum[review.regionCode, default: 0] += review.rating
        }

        let regions = Set(aggregates.keys).union(writtenCount.keys)
        let summaries = regions.compactMap { region -> CountryRatings? in
            guard !region.isEmpty else { return nil }
            let written = writtenCount[region] ?? 0
            let agg = aggregates[region]
            let total = max(agg?.count ?? 0, written)
            guard total > 0 else { return nil }
            let avg: Double
            if let agg, agg.count > 0 {
                avg = agg.avg
            } else if written > 0 {
                avg = Double(writtenRatingSum[region] ?? 0) / Double(written)
            } else {
                avg = 0
            }
            return CountryRatings(
                regionCode: region,
                totalRatings: total,
                averageRating: avg,
                writtenReviewCount: written
            )
        }
        // Most ratings first; on a tie, countries with written reviews rank above silent-only ones.
        return summaries.sorted { a, b in
            if a.totalRatings != b.totalRatings { return a.totalRatings > b.totalRatings }
            if a.writtenReviewCount != b.writtenReviewCount { return a.writtenReviewCount > b.writtenReviewCount }
            return a.regionCode < b.regionCode
        }
    }

    /// Poll each App Store storefront's iTunes lookup for its rating count + average.
    /// Also surfaces the numeric track id (same across storefronts) for later histogram lookups.
    /// Regions that couldn't be read come back in `failed`; ones without ratings in neither.
    private func fetchCountryAggregates() async -> (aggregates: [String: (count: Int, avg: Double)], failed: [String], trackID: Int?) {
        let bundleID = self.bundleID
        return await withTaskGroup(of: (region: String, result: ITunesAppResult?, failed: Bool).self) { group in
            for region in TerritoryHelper.storefronts {
                group.addTask {
                    let cc = region.lowercased()
                    guard let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundleID)&country=\(cc)") else {
                        return (region, nil, true)
                    }
                    do {
                        let (data, response) = try await URLSession.shared.data(from: url)
                        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return (region, nil, true) }
                        return (region, try JSONDecoder().decode(ITunesLookupResponse.self, from: data).results.first, false)
                    } catch {
                        return (region, nil, true)
                    }
                }
            }
            var result: [String: (count: Int, avg: Double)] = [:]
            var failed: [String] = []
            var trackID: Int?
            for await item in group {
                if item.failed {
                    failed.append(item.region)
                } else if let app = item.result, let count = app.userRatingCount, count > 0 {
                    result[item.region] = (count, app.averageUserRating ?? 0)
                    if trackID == nil { trackID = app.trackId }
                }
            }
            return (result, failed, trackID)
        }
    }

    // MARK: - Star distribution (per country)

    /// Lazily fetch the per-country star breakdown the App Store product page embeds.
    /// Cached after the first fetch so re-selecting a country is instant.
    func loadHistogram(for region: String) async {
        guard histograms[region] == nil, loadingHistogramRegion != region else { return }
        loadingHistogramRegion = region
        let counts = await fetchHistogram(region: region)
        if let counts {
            histograms[region] = counts
            trackHistogram(counts, region: region)
        }
        if loadingHistogramRegion == region { loadingHistogramRegion = nil }
    }

    /// Fetch every country's star breakdown in the background, one at a time (Apple rate-limits
    /// the product pages), so each has a stored baseline and later new ratings get exact stars.
    private func prefetchHistograms() async {
        guard !isPrefetchingHistograms else { return }
        isPrefetchingHistograms = true
        defer { isPrefetchingHistograms = false }
        for region in countries.map(\.regionCode) where histograms[region] == nil {
            if Task.isCancelled { return }
            await loadHistogram(for: region)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    /// Roll and persist this storefront's day-anchored histogram, and record per-star gains.
    private func trackHistogram(_ counts: [Int], region: String) {
        let key = "ratingHistograms_\(appID)"
        var stored = (UserDefaults.standard.data(forKey: key))
            .flatMap { try? JSONDecoder().decode([String: HistogramTracking].self, from: $0) } ?? [:]
        let now = Date()
        let anchor: [Int]
        let anchorAt: Date
        if let saved = stored[region] {
            let sameDay = Calendar.current.isDate(saved.latestAt, inSameDayAs: now)
            anchor = sameDay ? saved.anchor : saved.latest
            anchorAt = sameDay ? saved.anchorAt : saved.latestAt
        } else {
            anchor = counts
            anchorAt = now
        }
        let gains = zip(counts, anchor).map { max($0 - $1, 0) }
        if gains.contains(where: { $0 > 0 }) { histogramGains[region] = gains }
        stored[region] = HistogramTracking(latest: counts, latestAt: now, anchor: anchor, anchorAt: anchorAt)
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// The App Store product page inlines `"ratingCounts":[5★,4★,3★,2★,1★]` per storefront.
    /// Apple rate-limits these pages, so we retry a couple of times on HTTP 429.
    private func fetchHistogram(region: String) async -> [Int]? {
        guard let trackID else { return nil }
        let cc = region.lowercased()
        guard let url = URL(string: "https://apps.apple.com/\(cc)/app/id\(trackID)") else { return nil }
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
        request.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
        let backoff: [UInt64] = [2, 5, 10, 20]
        for attempt in 0..<backoff.count {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 429 {
                    if attempt == backoff.count - 1 { return nil }
                    try? await Task.sleep(nanoseconds: backoff[attempt] * 1_000_000_000)
                    continue
                }
                guard status == 200, let html = String(data: data, encoding: .utf8) else { return nil }
                return Self.parseHistogram(html)
            } catch {
                return nil
            }
        }
        return nil
    }

    /// Extract `"ratingCounts":[a,b,c,d,e]` → [5★, 4★, 3★, 2★, 1★].
    /// Apple sometimes returns these as floats (e.g. `120.00000000000001`), so parse as Double and round.
    static func parseHistogram(_ html: String) -> [Int]? {
        let pattern = #""ratingCounts":\[([\d.]+),([\d.]+),([\d.]+),([\d.]+),([\d.]+)\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        guard let match = regex.firstMatch(in: html, range: range) else { return nil }
        var counts: [Int] = []
        for i in 1...5 {
            guard let r = Range(match.range(at: i), in: html), let value = Double(html[r]) else { return nil }
            counts.append(Int(value.rounded()))
        }
        return counts
    }

    private static func parseDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        return dateParser.date(from: string) ?? dateParserNoFraction.date(from: string)
    }
}
