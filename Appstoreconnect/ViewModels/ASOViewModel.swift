import Foundation

// MARK: - Domain Models

/// A search term the user tracks for this app.
struct ASOKeyword: Identifiable, Codable, Sendable, Hashable {
    var id: UUID = UUID()
    var term: String
    var addedAt: Date = Date()
}

/// One recorded position for a keyword, kept so the row can draw a trend over time.
struct RankPoint: Codable, Sendable, Hashable, Identifiable {
    let date: Date
    let position: Int?   // nil = the app wasn't in the searched window at that time
    var id: Date { date }
}

/// An app competing for a keyword, shown as the "top ranking apps" for that term.
nonisolated struct CompetitorApp: Codable, Sendable, Hashable, Identifiable {
    let id: Int
    let name: String
    let iconURL: String?
}

/// The latest known standing for one keyword in one storefront.
struct KeywordRank: Codable, Sendable {
    var position: Int?           // nil = outside the top `resultCount` results
    var previousPosition: Int?   // the position at the check before this one
    var checkedAt: Date
    var resultCount: Int         // how many apps compete for this term in this storefront
    var topApp: String?
    var history: [RankPoint] = []

    // Added after the first release of this tab — optional so older stored ranks still decode.

    /// 0–100, derived from where Apple's own App Store autocomplete ranks this term.
    var popularity: Int?
    /// Plain-language account of how `popularity` was derived, for the tooltip.
    var popularityDetail: String?
    /// 0–100, derived from how established the apps already ranking for this term are.
    var difficulty: Int?
    /// Median rating count across the top 10 results — what `difficulty` is computed from.
    var topTenMedianRatings: Int?
    var topApps: [CompetitorApp]?

    /// Positive = moved up the results since the previous check.
    var change: Int? {
        guard let position, let previousPosition else { return nil }
        let delta = previousPosition - position
        return delta == 0 ? nil : delta
    }

    /// History points that actually placed, for charting.
    var chartPoints: [RankPoint] { history }
}

/// Result of a single storefront lookup — crosses actor boundaries out of the search task group.
nonisolated struct RankLookup: Sendable {
    let position: Int?
    let resultCount: Int
    let topApps: [CompetitorApp]
    let difficulty: Int?
    let topTenMedianRatings: Int?
    let popularity: Int?
    let popularityDetail: String?
}

/// A keyword idea harvested from the App Store's own search suggestions.
struct KeywordSuggestion: Identifiable, Sendable, Hashable {
    var id: String { term }
    let term: String
    /// 0–100, from how high the App Store ranks this term among its suggestions.
    let popularity: Int
    /// The tracked terms that surfaced it, for the tooltip.
    let sources: [String]
}

enum ASOSort: String, CaseIterable, Identifiable, Sendable {
    case best, worst, popular, difficult, alphabetical, recent
    var id: String { rawValue }

    var label: String {
        switch self {
        case .best: return "Best rank"
        case .worst: return "Worst rank"
        case .popular: return "Most popular"
        case .difficult: return "Hardest"
        case .alphabetical: return "A–Z"
        case .recent: return "Recently added"
        }
    }
}

// MARK: - ViewModel

/// Tracks a keyword list per localization and looks up, for each term: where the app ranks,
/// how popular the term is, and how contested it is — all in a chosen storefront.
///
/// Keywords are scoped by locale because that's how App Store Connect works: every
/// localization carries its own 100-character keyword field. Ranks only depend on
/// (term, storefront), so two localizations tracking the same term share one lookup.
@Observable
final class ASOViewModel {
    let appName: String
    private let api: AppStoreConnectAPI
    private let appID: String
    private let bundleID: String

    /// How deep we look before calling a keyword "not ranking" (the API's own ceiling).
    nonisolated static let searchDepth = 200

    /// App Store Connect's hard limit on the keyword field, per localization.
    nonisolated static let keywordFieldLimit = 100

    private(set) var keywordsByLocale: [String: [ASOKeyword]] = [:]
    private(set) var ranks: [String: KeywordRank] = [:]   // "REGION|term" -> rank

    /// Locales offered in the tab strip, seeded from the app's version localizations.
    private(set) var availableLocales: [String] = []

    /// The live keyword field per locale, straight from App Store Connect.
    private(set) var storeKeywords: [String: String] = [:]
    /// Which version those keyword fields were read from, for the panel's caption.
    private(set) var keywordSourceVersion: String?
    var isLoadingStoreKeywords: Bool { storeKeywordsTask != nil }
    private var hasLoadedStoreKeywords = false
    private var storeKeywordsTask: Task<Void, Never>?
    /// The platform the editor shows, once it's known; keywords are read from that platform's versions.
    @ObservationIgnored var preferredPlatform: (() -> AppPlatform?)?
    /// Locales whose App Store keywords were already adopted once, so deleting a term doesn't
    /// bring it back on the next load.
    private var seededLocales: Set<String> = []

    /// Terms with a check in flight, so rows can show their own spinner. Keyed by market and term like
    /// `ranks`: markets that share a localization check the same terms separately.
    private(set) var checkingTerms: Set<String> = []
    /// Terms whose last check failed (network error or storefront rate limit), keyed the same way.
    private(set) var failedTerms: Set<String> = []

    /// Size of the current run, so the header can show progress. Runs can overlap (adding a
    /// keyword while a full re-check is going), so this counts every term still queued, and
    /// resets once nothing is in flight.
    private(set) var totalToCheck = 0
    var checkedCount: Int { max(totalToCheck - checkingTerms.count, 0) }

    private(set) var trackID: Int?
    private(set) var isResolvingApp = false
    var errorMessage: String?

    /// Top-chart standings per storefront: "US" -> ranking. Charts are app-wide rather than
    /// per-keyword, so unlike `ranks` they're keyed by market alone.
    private(set) var categoryRanks: [String: CategoryRanking] = [:]
    private(set) var isCheckingCategories = false

    /// Apple refreshes the top charts a few times a day, so anything younger than this is reused.
    private static let categoryFreshness: TimeInterval = 6 * 60 * 60

    /// The market being viewed — the one selector for the whole tab. Language follows from it,
    /// because a storefront shows exactly one localization of the app.
    var region: String = "US" {
        didSet {
            guard region != oldValue else { return }
            UserDefaults.standard.set(region, forKey: Self.marketKey(appID: appID))
        }
    }

    /// The app's fallback localization, from App Store Connect.
    private(set) var primaryLocale: String?

    /// The localization whose keyword field actually applies in the current market: the one
    /// matching that storefront's language if the app has it, otherwise the app's primary.
    var selectedLocale: String { localeServing(region) }

    func localeServing(_ market: String) -> String {
        let matches = availableLocales.filter { LocaleHelper.storefront(for: $0) == market }
        if matches.count == 1 { return matches[0] }
        if !matches.isEmpty {
            // Spain can ship both ca and es-ES: the localization that names the storefront
            // explicitly outranks one that only maps to it by language.
            let explicit = matches.filter { $0.uppercased().hasSuffix("-\(market)") }
            let pool = explicit.isEmpty ? matches : explicit
            // Canada can ship both en-CA and fr-CA: the app's own primary language breaks the tie.
            if let language = primaryLocale?.split(separator: "-").first.map(String.init),
               let sameLanguage = pool.first(where: { $0.split(separator: "-").first.map(String.init) == language }) {
                return sameLanguage
            }
            return pool[0]
        }
        // No localization of its own — the storefront shows the app's primary language.
        if let primary = primaryLocale, availableLocales.isEmpty || availableLocales.contains(primary) {
            return primary
        }
        return availableLocales.contains("en-US") ? "en-US" : (availableLocales.first ?? "en-US")
    }

    /// Localizations Apple's public endpoints can't measure — bn-BD is the only App Store
    /// locale with no storefront that answers search, so its keywords can't be ranked.
    var unreachableLocales: [String] {
        availableLocales.filter { LocaleHelper.storefront(for: $0) == nil }
    }

    /// True when this market shows another localization's keywords because it has none of its own.
    var isUsingFallbackLocale: Bool {
        !availableLocales.contains { LocaleHelper.storefront(for: $0) == region }
    }

    /// Markets to offer in the strip: one per localization the app ships, plus pinned extras.
    var displayedMarkets: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for market in favoriteRegions where !seen.contains(market) {
            result.append(market)
            seen.insert(market)
        }
        for locale in availableLocales {
            guard let market = LocaleHelper.storefront(for: locale), !seen.contains(market) else { continue }
            result.append(market)
            seen.insert(market)
        }
        if !seen.contains(region) { result.insert(region, at: 0) }
        return result
    }

    /// Jumps to whichever market a localization serves — used after pasting into another locale.
    func focus(locale: String) {
        guard let market = LocaleHelper.storefront(for: locale) else { return }
        region = market
    }

    /// Storefronts pinned to the market strip. Deliberately global rather than per app or
    /// per profile — the markets someone cares about are the same wherever they're looking.
    var favoriteRegions: [String] = [] {
        didSet {
            guard favoriteRegions != oldValue else { return }
            UserDefaults.standard.set(favoriteRegions, forKey: Self.favoriteRegionsKey)
        }
    }

    func isPinned(_ region: String) -> Bool { favoriteRegions.contains(region) }

    func pin(_ region: String) {
        guard !favoriteRegions.contains(region) else { return }
        favoriteRegions.append(region)
    }

    func unpin(_ region: String) {
        favoriteRegions.removeAll { $0 == region }
    }

    var sort: ASOSort = .best
    var newKeywordText = ""

    // MARK: Suggestions

    private(set) var suggestions: [KeywordSuggestion] = []
    private(set) var isLoadingSuggestions = false
    /// Counts loads and market changes, so a load that was overtaken can tell and drop its results.
    private var suggestionsRequest = 0
    private(set) var suggestionsLoadedFor: String?   // "REGION|locale" the current list belongs to
    var showSuggestions = false
    var suggestionSeed = ""

    var isChecking: Bool { !checkingTerms.isEmpty }

    init(credentials: ProfileCredentials, appID: String, bundleID: String, appName: String) {
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
        self.bundleID = bundleID
        self.appName = appName
        self.keywordsByLocale = Self.loadKeywords(appID: appID)
        self.region = Self.loadMarket(appID: appID) ?? "US"
        self.ranks = Self.loadRanks(appID: appID)
        self.categoryRanks = Self.loadCategoryRanks(appID: appID)
        self.seededLocales = Set(UserDefaults.standard.stringArray(forKey: Self.seededKey(appID: appID)) ?? [])
        self.favoriteRegions = UserDefaults.standard.stringArray(forKey: Self.favoriteRegionsKey) ?? []
    }

    // MARK: - App Store Connect keywords

    /// Reads the keyword field of every localization. Deliberately independent of the Text tab:
    /// that one only loads an *editable* version, and an app whose versions are all released
    /// has none — but its live keywords are exactly what we want to track.
    func loadStoreKeywords(force: Bool = false) async {
        if !force {
            guard !hasLoadedStoreKeywords else { return }
            if let storeKeywordsTask { return await storeKeywordsTask.value }
        }
        storeKeywordsTask?.cancel()
        // Outside the calling view's task, so leaving the screen doesn't stop it halfway.
        let task = Task { await readStoreKeywords() }
        storeKeywordsTask = task
        await task.value
        if storeKeywordsTask == task { storeKeywordsTask = nil }
    }

    /// The fields changed on App Store Connect; read them again when next shown.
    func invalidateStoreKeywords() {
        storeKeywordsTask?.cancel()
        storeKeywordsTask = nil
        hasLoadedStoreKeywords = false
    }

    private func readStoreKeywords() async {
        do {
            async let primaryTask = try? api.fetchPrimaryLocale(appID: appID)
            let versions = AppPlatform.versions(try await api.fetchVersions(appID: appID, platform: nil), preferring: preferredPlatform?())
            let primary = await primaryTask ?? nil
            try Task.checkCancellation()
            primaryLocale = primary
            guard !versions.isEmpty else {
                errorMessage = "This app has no App Store versions to read keywords from."
                return
            }

            // Walk newest-first (editable draft ahead of released versions) until we find a
            // version that actually carries keywords — a fresh draft often has none yet.
            for version in Self.candidateVersions(versions).prefix(3) {
                let localizations = try await api.fetchLocalizations(versionID: version.id)
                try Task.checkCancellation()
                guard !localizations.isEmpty else { continue }

                var fields: [String: String] = [:]
                for localization in localizations {
                    fields[localization.attributes.locale] = (localization.attributes.keywords ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }

                seed(locales: localizations.map(\.attributes.locale).sorted())
                storeKeywords = fields
                keywordSourceVersion = version.attributes.versionString
                if fields.values.contains(where: { !$0.isEmpty }) { break }
            }

            adoptStoreKeywords()
            hasLoadedStoreKeywords = true
        } catch {
            // Replaced by a newer load, which reports for itself.
            guard !Task.isCancelled else { return }
            errorMessage = "Couldn't read the App Store keyword fields: \(error.localizedDescription)"
        }
    }

    /// Editable draft first, then released versions newest-first.
    private static func candidateVersions(_ versions: [AppStoreVersionResource]) -> [AppStoreVersionResource] {
        let editableStates: Set<String> = [
            "PREPARE_FOR_SUBMISSION", "WAITING_FOR_REVIEW", "IN_REVIEW", "DEVELOPER_REJECTED",
            "REJECTED", "METADATA_REJECTED", "INVALID_BINARY", "READY_FOR_REVIEW",
        ]
        let newestFirst = versions.sorted {
            $0.attributes.versionString.compare($1.attributes.versionString, options: .numeric) == .orderedDescending
        }
        let isEditable = { (version: AppStoreVersionResource) in
            editableStates.contains(version.attributes.appVersionState ?? "")
        }
        return newestFirst.filter(isEditable) + newestFirst.filter { !isEditable($0) }
    }

    /// Tracks each localization's App Store keywords the first time we see them, so the list
    /// starts out mirroring what's actually live. Locales already seeded are left alone.
    private func adoptStoreKeywords() {
        var adopted = false
        for (locale, field) in storeKeywords where !field.isEmpty && !seededLocales.contains(locale) {
            seededLocales.insert(locale)
            adopted = true
            addKeywords(from: field, to: locale)
        }
        guard adopted else { return }
        UserDefaults.standard.set(Array(seededLocales), forKey: Self.seededKey(appID: appID))
    }

    /// Terms in the App Store keyword field for `locale` that aren't tracked yet.
    func untrackedStoreTerms(for locale: String) -> [String] {
        guard let field = storeKeywords[locale], !field.isEmpty else { return [] }
        return untrackedTerms(from: field, locale: locale)
    }

    /// Records the localizations the app ships. When nothing has been chosen yet, opens on the
    /// market of the app's primary language rather than an arbitrary storefront.
    func seed(locales: [String]) {
        availableLocales = locales
        guard Self.loadMarket(appID: appID) == nil else { return }
        if let primary = primaryLocale, let market = LocaleHelper.storefront(for: primary) {
            region = market
        } else if let first = locales.first, let market = LocaleHelper.storefront(for: first) {
            region = market
        }
    }

    // MARK: - Lookup accessors

    /// Keywords tracked for the localization currently on screen.
    var keywords: [ASOKeyword] { keywordsByLocale[selectedLocale] ?? [] }

    func keywordCount(for locale: String) -> Int { keywordsByLocale[locale]?.count ?? 0 }

    /// Total across every localization.
    var totalKeywordCount: Int { keywordsByLocale.values.reduce(0) { $0 + $1.count } }

    static func rankKey(region: String, term: String) -> String {
        "\(region.uppercased())|\(term.lowercased())"
    }

    func rank(for keyword: ASOKeyword) -> KeywordRank? {
        rank(forTerm: keyword.term)
    }

    /// Works for any term, tracked or not — suggestions read their standing from the same cache.
    func rank(forTerm term: String) -> KeywordRank? {
        ranks[Self.rankKey(region: region, term: term)]
    }

    func isChecking(term: String) -> Bool {
        checkingTerms.contains(Self.rankKey(region: region, term: term))
    }

    func isChecking(_ keyword: ASOKeyword) -> Bool {
        isChecking(term: keyword.term)
    }

    func didFail(_ keyword: ASOKeyword) -> Bool {
        failedTerms.contains(Self.rankKey(region: region, term: keyword.term))
    }

    /// Keywords in the order the list should render them. Unranked terms sink to the bottom of
    /// the rank-ordered sorts so the actionable rows stay on top.
    var sortedKeywords: [ASOKeyword] {
        switch sort {
        case .best:
            return keywords.sorted { (position(of: $0) ?? .max) < (position(of: $1) ?? .max) }
        case .worst:
            // Unranked terms are the worst case of all, so they lead here.
            return keywords.sorted { (position(of: $0) ?? .max) > (position(of: $1) ?? .max) }
        case .popular:
            return keywords.sorted { (rank(for: $0)?.popularity ?? -1) > (rank(for: $1)?.popularity ?? -1) }
        case .difficult:
            return keywords.sorted { (rank(for: $0)?.difficulty ?? -1) > (rank(for: $1)?.difficulty ?? -1) }
        case .alphabetical:
            return keywords.sorted { $0.term.localizedCaseInsensitiveCompare($1.term) == .orderedAscending }
        case .recent:
            return keywords.sorted { $0.addedAt > $1.addedAt }
        }
    }

    private func position(of keyword: ASOKeyword) -> Int? {
        rank(for: keyword)?.position
    }

    // MARK: - Summary

    var topTenCount: Int { keywords.compactMap { position(of: $0) }.filter { $0 <= 10 }.count }
    var topFiftyCount: Int { keywords.compactMap { position(of: $0) }.filter { $0 <= 50 }.count }

    /// Keywords that have been checked in this storefront but didn't place.
    var notRankingCount: Int {
        keywords.filter { rank(for: $0) != nil && position(of: $0) == nil }.count
    }

    var averagePosition: Double? {
        let positions = keywords.compactMap { position(of: $0) }
        guard !positions.isEmpty else { return nil }
        return Double(positions.reduce(0, +)) / Double(positions.count)
    }

    var bestPosition: Int? { keywords.compactMap { position(of: $0) }.min() }

    /// Net places gained across every keyword since the previous check — the headline "progress".
    var netChange: Int {
        keywords.compactMap { rank(for: $0)?.change }.reduce(0, +)
    }

    /// Most recent check across all keywords in this storefront.
    var lastCheckedAt: Date? {
        keywords.compactMap { rank(for: $0)?.checkedAt }.max()
    }

    // MARK: - Editing the keyword list

    /// Splits an App Store Connect keyword string into terms. ASC uses commas; we also accept
    /// semicolons and line breaks so a paste from anywhere works.
    static func parseTerms(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" || $0 == "\t" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0.count <= 120 }
    }

    /// Terms in an App Store Connect keyword string that this localization isn't tracking yet.
    func untrackedTerms(from text: String, locale: String) -> [String] {
        let tracked = Set((keywordsByLocale[locale] ?? []).map { $0.term.lowercased() })
        var seen = Set<String>()
        return Self.parseTerms(text).filter { term in
            let key = term.lowercased()
            guard !tracked.contains(key), !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
    }

    /// Adds every term in `text` to one localization, skipping duplicates. Terms landing in the
    /// visible localization are checked right away. Returns the terms that were actually added.
    @discardableResult
    func addKeywords(from text: String, to locale: String? = nil) -> [String] {
        let locale = locale ?? selectedLocale
        var bucket = keywordsByLocale[locale] ?? []
        var seen = Set(bucket.map { $0.term.lowercased() })
        var added: [ASOKeyword] = []

        for term in Self.parseTerms(text) where !seen.contains(term.lowercased()) {
            seen.insert(term.lowercased())
            added.append(ASOKeyword(term: term))
        }

        guard !added.isEmpty else { return [] }
        bucket.append(contentsOf: added)
        keywordsByLocale[locale] = bucket
        persistKeywords()

        let terms = added.map(\.term)
        // A bulk import across every localization would otherwise fire hundreds of lookups —
        // only what's on screen gets checked automatically.
        if locale == selectedLocale {
            Task { await check(terms: terms) }
        }
        return terms
    }

    func remove(_ keyword: ASOKeyword) {
        keywordsByLocale[selectedLocale]?.removeAll { $0.id == keyword.id }
        persistKeywords()
    }

    /// Clears the visible localization only — other locales keep their lists.
    func removeAll() {
        keywordsByLocale[selectedLocale] = []
        persistKeywords()
    }

    // MARK: - Suggested keywords

    /// Harvests keyword ideas from the App Store's own search suggestions for this storefront.
    /// Seeds are what you already track (plus the app's name and, optionally, a term you type),
    /// so the ideas stay in the same neighbourhood as the app — and in the storefront's language.
    func loadSuggestions(seed: String? = nil) async {
        guard !isLoadingSuggestions else { return }
        suggestionsRequest += 1
        let request = suggestionsRequest
        isLoadingSuggestions = true
        defer { if request == suggestionsRequest { isLoadingSuggestions = false } }

        let region = self.region
        let seeds = suggestionSeeds(extra: seed)
        guard !seeds.isEmpty else {
            suggestions = []
            return
        }

        var scored: [String: (score: Int, sources: [String])] = [:]
        let batchSize = 4
        for start in stride(from: 0, to: seeds.count, by: batchSize) {
            let batch = Array(seeds[start..<min(start + batchSize, seeds.count)])
            let lists = await withTaskGroup(of: (String, [String], [String]).self) { group in
                for seed in batch {
                    group.addTask {
                        // The seed itself gives close completions; its prefix gives neighbours.
                        let deep = await Self.hintsCache.hints(prefix: seed, region: region) ?? []
                        let broadPrefix = String(seed.prefix(Self.prefixLength(for: seed)))
                            .trimmingCharacters(in: .whitespaces)
                        let broad = broadPrefix.count >= 2
                            ? await Self.hintsCache.hints(prefix: broadPrefix, region: region) ?? []
                            : []
                        return (seed, deep, broad)
                    }
                }
                var collected: [(String, [String], [String])] = []
                for await result in group { collected.append(result) }
                return collected
            }
            // The market changed meanwhile: these ideas belong to the old one.
            guard request == suggestionsRequest else { return }

            for (seed, deep, broad) in lists {
                Self.merge(deep, seed: seed, into: &scored)
                Self.merge(broad, seed: seed, into: &scored)
            }
        }

        let tracked = Set(keywords.map { $0.term.lowercased() })
        let seedSet = Set(seeds.map { $0.lowercased() })
        suggestions = scored
            .filter { term, _ in
                !tracked.contains(term) && !seedSet.contains(term) && term.count <= 45 && term.count >= 2
            }
            .map { term, entry in
                // A term several seeds agree on is more central to the app's space.
                KeywordSuggestion(
                    term: term,
                    popularity: min(100, entry.score + (entry.sources.count - 1) * 5),
                    sources: entry.sources
                )
            }
            .sorted { $0.popularity != $1.popularity ? $0.popularity > $1.popularity : $0.term < $1.term }
            .prefix(40)
            .map { $0 }

        suggestionsLoadedFor = "\(region)|\(selectedLocale)"

        // Fill in where the app already stands for the strongest ideas. Detached so the chips
        // appear immediately and gain their numbers as the lookups land.
        Task { await analyzeSuggestions() }
    }

    /// Looks up rank and competition for suggestions *without* tracking them. Results land in
    /// the same rank cache, so adding one afterwards needs no second lookup.
    func analyzeSuggestions(limit: Int = 12) async {
        await check(terms: suggestionTermsNeedingAnalysis(limit: limit))
    }

    /// Suggestions that are neither tracked nor already measured in this storefront.
    func suggestionTermsNeedingAnalysis(limit: Int = .max) -> [String] {
        let tracked = Set(keywords.map { $0.term.lowercased() })
        return suggestions
            .filter { !tracked.contains($0.term.lowercased()) && rank(forTerm: $0.term) == nil }
            .prefix(limit)
            .map(\.term)
    }

    /// Suggestions belong to one storefront and localization; drop them when either changes, along
    /// with a load still running for the old one.
    func clearSuggestions() {
        suggestionsRequest += 1
        isLoadingSuggestions = false
        suggestions = []
        suggestionsLoadedFor = nil
    }

    private func suggestionSeeds(extra: String?) -> [String] {
        var seeds: [String] = []
        if let extra = extra?.trimmingCharacters(in: .whitespacesAndNewlines), !extra.isEmpty {
            seeds.append(extra)
        }
        // Most recently added keywords first — they're what the user is working on.
        seeds.append(contentsOf: keywords.suffix(6).map(\.term).reversed())
        if let field = storeKeywords[selectedLocale] {
            seeds.append(contentsOf: Self.parseTerms(field).prefix(4))
        }
        seeds.append(contentsOf: Self.words(in: appName).prefix(2))

        var seen = Set<String>()
        return seeds.compactMap { seed -> String? in
            let term = seed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard term.count >= 2, !seen.contains(term) else { return nil }
            seen.insert(term)
            return term
        }
        .prefix(8)
        .map { $0 }
    }

    /// Meaningful words in an app name — "TimeTill: Countdown & Widgets" → countdown, widgets.
    private static func words(in name: String) -> [String] {
        name.split { !$0.isLetter && !$0.isNumber }
            .map { $0.lowercased() }
            .filter { $0.count >= 4 }
    }

    private static func merge(
        _ terms: [String],
        seed: String,
        into scored: inout [String: (score: Int, sources: [String])]
    ) {
        for (index, term) in terms.enumerated() {
            let key = term.lowercased()
            var entry = scored[key] ?? (score: 0, sources: [])
            entry.score = max(entry.score, max(35, 100 - index * 7))
            if !entry.sources.contains(seed) { entry.sources.append(seed) }
            scored[key] = entry
        }
    }

    // MARK: - Rank checking

    func checkAll() async {
        guard !isChecking else { return }
        await check(terms: keywords.map(\.term))
    }

    func check(_ keyword: ASOKeyword) async {
        await check(terms: [keyword.term])
    }

    /// Checks the terms that have no recorded position in the current storefront — used when
    /// switching localizations so the list fills in without re-querying what we already know.
    func checkMissing() async {
        let missing = keywords.filter { rank(for: $0) == nil }.map(\.term)
        await check(terms: missing)
    }

    /// Runs the lookups in small concurrent batches. Apple's endpoints throttle aggressively,
    /// so a handful at a time keeps whole runs from being rejected.
    private func check(terms: [String]) async {
        // The market these terms were picked for; it can change while this waits below.
        let region = self.region
        func key(_ term: String) -> String { Self.rankKey(region: region, term: term) }
        // Skip anything a concurrent run already has in flight.
        let terms = terms.filter { !checkingTerms.contains(key($0)) }
        guard !terms.isEmpty else { return }

        guard let trackID = await resolveTrackID() else {
            errorMessage = "Couldn't find “\(appName)” on the App Store (bundle ID \(bundleID)). Rankings are only available once the app is published."
            return
        }

        errorMessage = nil
        let pending = terms.map(key)
        checkingTerms.formUnion(pending)
        failedTerms.subtract(pending)
        totalToCheck += terms.count

        let batchSize = 4
        for start in stride(from: 0, to: terms.count, by: batchSize) {
            let batch = Array(terms[start..<min(start + batchSize, terms.count)])
            let results = await withTaskGroup(of: (String, RankLookup?).self) { group in
                for term in batch {
                    group.addTask {
                        (term, await Self.lookup(term: term, region: region, trackID: trackID))
                    }
                }
                var collected: [(String, RankLookup?)] = []
                for await result in group { collected.append(result) }
                return collected
            }

            for (term, lookup) in results {
                apply(lookup, term: term, region: region)
                checkingTerms.remove(key(term))
            }
            persistRanks()
        }

        checkingTerms.subtract(pending)
        if checkingTerms.isEmpty { totalToCheck = 0 }
    }

    /// Folds one lookup into the stored rank, carrying the old position forward as the delta
    /// baseline and appending to the trend history.
    private func apply(_ lookup: RankLookup?, term: String, region: String) {
        let key = Self.rankKey(region: region, term: term)
        guard let lookup else {
            failedTerms.insert(key)
            return
        }
        failedTerms.remove(key)

        let existing = ranks[key]
        var history = existing?.history ?? []
        history.append(RankPoint(date: Date(), position: lookup.position))
        if history.count > 90 { history.removeFirst(history.count - 90) }

        ranks[key] = KeywordRank(
            position: lookup.position,
            previousPosition: existing?.position,
            checkedAt: Date(),
            resultCount: lookup.resultCount,
            topApp: lookup.topApps.first?.name,
            history: history,
            // Popularity needs a storefront we have an id for; keep the last known value if
            // this run couldn't measure it.
            popularity: lookup.popularity ?? existing?.popularity,
            popularityDetail: lookup.popularityDetail ?? existing?.popularityDetail,
            difficulty: lookup.difficulty ?? existing?.difficulty,
            topTenMedianRatings: lookup.topTenMedianRatings ?? existing?.topTenMedianRatings,
            topApps: lookup.topApps.isEmpty ? existing?.topApps : lookup.topApps
        )
    }

    // MARK: - Category charts

    /// Where the app itself stands on the current market's top charts.
    var categoryRanking: CategoryRanking? { categoryRanks[region.uppercased()] }

    /// True when this market has no numeric storefront id, so its charts can't be read at all.
    var categoriesUnavailable: Bool { !TopCharts.isSupported(region: region) }

    /// Reads the top charts of every category the app is listed in, plus the storefront-wide
    /// chart, and records where the app placed. Skipped when the market's last check is still
    /// fresh — the charts themselves only move a few times a day.
    func checkCategoryRanks(force: Bool = false) async {
        // Switching market while a check is in flight is the common case; wait the old run out
        // rather than dropping the new market's, which would leave it with no badges at all.
        while isCheckingCategories { try? await Task.sleep(nanoseconds: 200_000_000) }

        let region = self.region
        let key = region.uppercased()
        guard TopCharts.isSupported(region: region) else { return }
        if !force, let existing = categoryRanks[key],
           Date().timeIntervalSince(existing.checkedAt) < Self.categoryFreshness { return }

        // Set before the first suspension point, so two callers can't both get past the wait.
        isCheckingCategories = true
        defer { isCheckingCategories = false }
        guard let trackID = await resolveTrackID() else { return }

        let genres = await TopCharts.genres(trackID: trackID, region: region)
        guard !genres.isEmpty else { return }

        let results = await withTaskGroup(of: CategoryChartResult?.self) { group in
            for genre in genres {
                group.addTask { await TopCharts.charts(for: genre, region: region, trackID: trackID) }
            }
            var collected: [CategoryChartResult] = []
            for await result in group {
                if let result { collected.append(result) }
            }
            return collected
        }
        // Every category failing means the storefront wouldn't answer; keep what we already had.
        guard !results.isEmpty else { return }

        // The lookup returns the app's own categories primary-first, with the storefront-wide
        // chart last; the task group finishes in whatever order, so restore that reading order.
        let order = Dictionary(
            genres.enumerated().map { ($0.element.id, $0.offset) },
            uniquingKeysWith: { first, _ in first }
        )
        let previous = categoryRanks[key]?.standings.reduce(into: [String: Int]()) { $0[$1.id] = $1.position }

        var standings = results.flatMap(\.standings).map { standing -> CategoryStanding in
            var standing = standing
            standing.previousPosition = previous?[standing.id]
            return standing
        }
        standings.sort {
            let left = order[$0.genre.id] ?? .max
            let right = order[$1.genre.id] ?? .max
            return left != right ? left < right : $0.chart.order < $1.chart.order
        }

        categoryRanks[key] = CategoryRanking(
            standings: standings,
            genres: results.map(\.genre).sorted { (order[$0.id] ?? .max) < (order[$1.id] ?? .max) },
            checkedAt: Date()
        )
        persistCategoryRanks()
    }

    // MARK: - App resolution

    /// The numeric App Store id, resolved once per session. Tries the selected storefront
    /// first, then the usual defaults, then sweeps every storefront before giving up.
    private func resolveTrackID() async -> Int? {
        if let trackID { return trackID }
        if isResolvingApp {
            // Another run is already resolving — wait it out instead of reporting a failure.
            while isResolvingApp { try? await Task.sleep(nanoseconds: 200_000_000) }
            return trackID
        }
        isResolvingApp = true
        defer { isResolvingApp = false }

        let resolved = await Self.findTrackID(bundleID: bundleID, preferring: region)
        trackID = resolved
        return resolved
    }

    /// Re-reads the App Store keyword fields and re-checks every keyword — the refresh button.
    func reload() async {
        trackID = nil
        failedTerms.removeAll()
        await Self.hintsCache.clear()
        await loadStoreKeywords(force: true)
        async let charts: Void = checkCategoryRanks(force: true)
        await checkAll()
        await charts
    }

    // MARK: - Networking (off the main actor)

    private nonisolated static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// One search + one autocomplete probe per term.
    private nonisolated static func lookup(term: String, region: String, trackID: Int) async -> RankLookup? {
        guard let search = await search(term: term, region: region) else { return nil }

        let index = search.firstIndex { $0.trackId == trackID }
        let topApps = search.prefix(3).map {
            CompetitorApp(id: $0.trackId ?? 0, name: $0.trackName ?? "", iconURL: $0.artworkUrl100)
        }

        // Difficulty: how established the apps already winning this term are. A term whose top
        // results all have six-figure rating counts is not one you break into quickly.
        let ratingCounts = search.prefix(10).compactMap { $0.userRatingCount }.sorted()
        var difficulty: Int?
        var median: Int?
        if ratingCounts.count >= 3 {
            let value = ratingCounts[ratingCounts.count / 2]
            median = value
            difficulty = min(100, max(0, Int((20 * log10(Double(max(value, 1)))).rounded())))
        }

        let popularity = await popularity(term: term, region: region)

        return RankLookup(
            position: index.map { $0 + 1 },
            resultCount: search.count,
            topApps: Array(topApps),
            difficulty: difficulty,
            topTenMedianRatings: median,
            popularity: popularity?.score,
            popularityDetail: popularity?.detail
        )
    }

    /// Searches one storefront for `term`. Returns nil when the storefront couldn't be queried
    /// at all — a failed check, which is different from the app simply not placing.
    private nonisolated static func search(term: String, region: String) async -> [ITunesAppResult]? {
        var components = URLComponents(string: "https://itunes.apple.com/search")
        components?.queryItems = [
            URLQueryItem(name: "term", value: term),
            URLQueryItem(name: "country", value: region.lowercased()),
            URLQueryItem(name: "entity", value: "software"),
            URLQueryItem(name: "limit", value: String(searchDepth)),
        ]
        guard let url = components?.url,
              let data = await StoreHTTP.get(url, headers: [
                  "User-Agent": userAgent,
                  "Accept": "application/json",
              ])
        else { return nil }
        return try? JSONDecoder().decode(ITunesLookupResponse.self, from: data).results
    }

    // MARK: - Popularity (App Store autocomplete)

    /// Apple's App Store autocomplete returns the most-searched completions of a prefix, in
    /// order. Where a term sits in that list is the closest thing to search volume Apple
    /// exposes publicly, so that's what `popularity` reports — not a licensed volume figure.
    private nonisolated static func popularity(term: String, region: String) async -> (score: Int, detail: String)? {
        guard StorefrontID.map[region.uppercased()] != nil else { return nil }
        let needle = term.lowercased().trimmingCharacters(in: .whitespaces)
        guard !needle.isEmpty else { return nil }

        // "how many days" would otherwise probe for "how " — trailing space and all.
        var prefix = String(needle.prefix(prefixLength(for: needle))).trimmingCharacters(in: .whitespaces)
        if prefix.count < 2 { prefix = needle.split(separator: " ").first.map(String.init) ?? needle }
        guard let suggestions = await hintsCache.hints(prefix: prefix, region: region) else { return nil }

        if let index = suggestions.firstIndex(where: { $0.lowercased() == needle }) {
            let score = max(35, 100 - index * 7)
            return (score, "Ranked #\(index + 1) of \(suggestions.count) App Store suggestions for “\(prefix)”.")
        }

        // Not a top completion of its prefix — check whether Apple suggests it at all.
        guard let exact = await hintsCache.hints(prefix: needle, region: region) else { return nil }
        if exact.contains(where: { $0.lowercased() == needle }) {
            return (25, "The App Store suggests this term, but it isn't a top-10 completion for “\(prefix)”.")
        }
        if !exact.isEmpty {
            return (12, "The App Store never suggests this exact term, though it does suggest \(exact.count) related ones.")
        }
        return (0, "The App Store's search suggestions don't recognise this term at all.")
    }

    /// CJK and Hangul pack far more meaning per character, so their prefixes are shorter.
    private nonisolated static func prefixLength(for term: String) -> Int {
        let isDense = term.unicodeScalars.contains { scalar in
            (0x3040...0x30FF).contains(scalar.value) ||   // kana
            (0x4E00...0x9FFF).contains(scalar.value) ||   // han
            (0xAC00...0xD7AF).contains(scalar.value)      // hangul
        }
        return isDense ? min(2, term.count) : min(4, term.count)
    }

    /// Shared across the whole run — many keywords share a prefix, and a re-check shouldn't
    /// re-ask Apple for the same suggestion list.
    private nonisolated static let hintsCache = HintsCache()

    private actor HintsCache {
        private var storage: [String: [String]] = [:]

        func clear() { storage.removeAll() }

        func hints(prefix: String, region: String) async -> [String]? {
            let key = "\(region.uppercased())|\(prefix)"
            if let cached = storage[key] { return cached }
            guard let fetched = await ASOViewModel.fetchHints(prefix: prefix, region: region) else { return nil }
            storage[key] = fetched
            return fetched
        }
    }

    /// The storefront-scoped autocomplete endpoint the App Store app itself uses. It answers
    /// with a plist, and only honours the storefront when the `X-Apple-Store-Front` header is set.
    fileprivate nonisolated static func fetchHints(prefix: String, region: String) async -> [String]? {
        guard let storefront = StorefrontID.map[region.uppercased()] else { return nil }
        var components = URLComponents(string: "https://search.itunes.apple.com/WebObjects/MZSearchHints.woa/wa/hints")
        components?.queryItems = [
            URLQueryItem(name: "clientApplication", value: "Software"),
            URLQueryItem(name: "term", value: prefix),
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.setValue("\(storefront),29", forHTTPHeaderField: "X-Apple-Store-Front")
        request.setValue("iTunes/12.11 (Macintosh; OS X 10.15.7)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
            guard let dict = plist as? [String: Any], let hints = dict["hints"] as? [[String: Any]] else { return nil }
            return hints.compactMap { $0["term"] as? String }
        } catch {
            return nil
        }
    }

    // MARK: - App resolution networking

    private nonisolated static func findTrackID(bundleID: String, preferring region: String) async -> Int? {
        for candidate in [region.uppercased(), "US", "GB"] {
            if let id = await lookupTrackID(bundleID: bundleID, region: candidate) { return id }
        }
        // Rare: the app ships only to storefronts we haven't tried yet.
        return await withTaskGroup(of: Int?.self) { group in
            for storefront in TerritoryHelper.storefronts {
                group.addTask { await lookupTrackID(bundleID: bundleID, region: storefront) }
            }
            for await found in group where found != nil {
                group.cancelAll()
                return found
            }
            return nil
        }
    }

    private nonisolated static func lookupTrackID(bundleID: String, region: String) async -> Int? {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleID),
            URLQueryItem(name: "country", value: region.lowercased()),
        ]
        guard let url = components?.url else { return nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            return try JSONDecoder().decode(ITunesLookupResponse.self, from: data).results.first?.trackId
        } catch {
            return nil
        }
    }

    // MARK: - Persistence

    private static func keywordsKey(appID: String) -> String { "asoKeywordsByLocale_\(appID)" }
    private static func legacyKeywordsKey(appID: String) -> String { "asoKeywords_\(appID)" }
    private static func ranksKey(appID: String) -> String { "asoRanks_\(appID)" }
    private static func categoryRanksKey(appID: String) -> String { "asoCategoryRanks_\(appID)" }
    private static func marketKey(appID: String) -> String { "asoMarket_\(appID)" }
    private static func localeKey(appID: String) -> String { "asoLocale_\(appID)" }
    private static func seededKey(appID: String) -> String { "asoSeededLocales_\(appID)" }
    private static let favoriteRegionsKey = "asoFavoriteRegions"

    private static func loadKeywords(appID: String) -> [String: [ASOKeyword]] {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: keywordsKey(appID: appID)),
           let decoded = try? JSONDecoder().decode([String: [ASOKeyword]].self, from: data) {
            return decoded
        }
        // Carry over the flat, locale-less list this tab used before keywords were per-localization.
        if let data = defaults.data(forKey: legacyKeywordsKey(appID: appID)),
           let legacy = try? JSONDecoder().decode([ASOKeyword].self, from: data),
           !legacy.isEmpty {
            let locale = defaults.string(forKey: localeKey(appID: appID)) ?? "en-US"
            return [locale: legacy]
        }
        return [:]
    }

    /// The stored market, or the one that used to be paired with the stored localization back
    /// when the two were chosen separately. nil means the user has never picked one.
    private static func loadMarket(appID: String) -> String? {
        let defaults = UserDefaults.standard
        if let market = defaults.string(forKey: marketKey(appID: appID)) { return market }
        if let locale = defaults.string(forKey: localeKey(appID: appID)),
           let market = LocaleHelper.storefront(for: locale) {
            return market
        }
        return defaults.string(forKey: "asoRegion_\(appID)")
    }

    private static func loadRanks(appID: String) -> [String: KeywordRank] {
        guard let data = UserDefaults.standard.data(forKey: ranksKey(appID: appID)) else { return [:] }
        return (try? JSONDecoder().decode([String: KeywordRank].self, from: data)) ?? [:]
    }

    private func persistKeywords() {
        guard let data = try? JSONEncoder().encode(keywordsByLocale) else { return }
        UserDefaults.standard.set(data, forKey: Self.keywordsKey(appID: appID))
    }

    private func persistRanks() {
        guard let data = try? JSONEncoder().encode(ranks) else { return }
        UserDefaults.standard.set(data, forKey: Self.ranksKey(appID: appID))
    }

    private static func loadCategoryRanks(appID: String) -> [String: CategoryRanking] {
        guard let data = UserDefaults.standard.data(forKey: categoryRanksKey(appID: appID)) else { return [:] }
        return (try? JSONDecoder().decode([String: CategoryRanking].self, from: data)) ?? [:]
    }

    private func persistCategoryRanks() {
        guard let data = try? JSONEncoder().encode(categoryRanks) else { return }
        UserDefaults.standard.set(data, forKey: Self.categoryRanksKey(appID: appID))
    }
}

// MARK: - Storefront IDs

/// Numeric storefront ids for the `X-Apple-Store-Front` header. Without one the autocomplete
/// endpoint answers with an empty list, so storefronts missing here simply get no popularity
/// score rather than a wrong one.
nonisolated enum StorefrontID {
    static let map: [String: Int] = [
        "US": 143441, "GB": 143444, "DE": 143443, "FR": 143442, "JP": 143462, "KR": 143466,
        "UA": 143492, "CA": 143455, "AU": 143460, "IT": 143450, "ES": 143454, "NL": 143452,
        "PL": 143478, "BR": 143503, "MX": 143468, "IN": 143467, "CN": 143465, "TW": 143470,
        "SA": 143479, "AE": 143481, "TR": 143480, "RU": 143469, "SE": 143456, "NO": 143457,
        "DK": 143458, "FI": 143447, "CH": 143459, "AT": 143445, "BE": 143446, "PT": 143453,
        "IE": 143449, "NZ": 143461, "HK": 143463, "SG": 143464, "ID": 143476, "TH": 143475,
        "VN": 143471, "MY": 143473, "PH": 143474, "IL": 143491, "CZ": 143489, "HU": 143482,
        "RO": 143486, "GR": 143448, "ZA": 143472, "EG": 143516, "KZ": 143517, "CL": 143483,
        "AR": 143505, "CO": 143501, "PE": 143507, "NG": 143561, "PK": 143477,
    ]
}
