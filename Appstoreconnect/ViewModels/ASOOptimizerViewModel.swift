import Foundation

/// A keyword worth considering for the keyword field, with its opportunity score.
struct OpportunityRow: Identifiable, Sendable {
    var id: String { term }
    let term: String
    let isTracked: Bool
    let opportunity: Int?
    let reason: String
    let rank: KeywordRank?
}

/// Works on top of the rank tracker (`ASOViewModel`): scores opportunities, builds the keyword
/// field, writes it to App Store Connect, and keeps the per-version keyword history with
/// great/good/weak/bad verdicts.
@MainActor
@Observable
final class ASOOptimizerViewModel {
    let tracker: ASOViewModel
    private let api: AppStoreConnectAPI
    private let appID: String

    // App Store Connect context
    /// Title and subtitle per locale; Apple indexes these, so the field shouldn't repeat them.
    private(set) var titles: [String: (name: String, subtitle: String)] = [:]
    private(set) var editableVersion: AppStoreVersionResource?
    /// Version localization ids of the editable version, for writing the keyword field.
    private(set) var editableLocalizationIDs: [String: String] = [:]
    var isLoadingContext: Bool { contextTask != nil }
    private var hasLoadedContext = false
    private var contextTask: Task<Void, Never>?

    // History
    private(set) var snapshots: [VersionKeywordSnapshot] = []
    var isLoadingHistory: Bool { historyTask != nil }
    private var hasLoadedHistory = false
    private var historyTask: Task<Void, Never>?

    // User decisions, persisted per app
    /// "locale|term" → the user's own verdict.
    private(set) var manualVerdicts: [String: KeywordVerdict] = [:]
    /// Terms the user put into (true) or took out of (false) the plan, per "locale|term".
    private(set) var planOverrides: [String: Bool] = [:]

    /// Called with the localization ID and the new field, so the text editor doesn't save the old one back.
    @ObservationIgnored var onKeywordsSaved: ((String, String) -> Void)?

    var isApplying = false
    var message: String?
    var errorMessage: String?

    init(tracker: ASOViewModel, credentials: ProfileCredentials, appID: String) {
        self.tracker = tracker
        self.api = AppStoreConnectAPI(credentials: credentials)
        self.appID = appID
        manualVerdicts = Self.load([String: KeywordVerdict].self, key: Self.verdictsKey(appID)) ?? [:]
        planOverrides = Self.load([String: Bool].self, key: Self.planKey(appID)) ?? [:]
        snapshots = Self.load([VersionKeywordSnapshot].self, key: Self.historyKey(appID)) ?? []
    }

    var locale: String { tracker.selectedLocale }
    var currentField: String { tracker.storeKeywords[locale] ?? "" }
    var title: String { titles[locale]?.name ?? "" }
    var subtitle: String { titles[locale]?.subtitle ?? "" }
    var canApply: Bool { editableLocalizationIDs[locale] != nil }

    // MARK: - Context

    func loadContextIfNeeded() async {
        guard !hasLoadedContext else { return }
        if let contextTask { return await contextTask.value }
        await loadContext()
    }

    /// Marks everything read from App Store Connect as out of date: a version was created, text was
    /// saved, or the user asked for a reload. It's read again when next shown.
    func invalidate() {
        contextTask?.cancel()
        contextTask = nil
        historyTask?.cancel()
        historyTask = nil
        hasLoadedContext = false
        hasLoadedHistory = false
        tracker.invalidateStoreKeywords()
    }

    func reloadInvalidated() async {
        async let context: Void = loadContextIfNeeded()
        async let history: Void = loadHistoryIfNeeded()
        async let keywords: Void = tracker.loadStoreKeywords()
        _ = await (context, history, keywords)
    }

    /// Runs outside the calling view's task, so leaving the screen doesn't stop it halfway.
    /// A newer load replaces one that's still running.
    func loadContext() async {
        contextTask?.cancel()
        let task = Task { await readContext() }
        contextTask = task
        await task.value
        if contextTask == task { contextTask = nil }
    }

    /// Title/subtitle (from the app info that's being edited, else the live one) and the
    /// editable version's localization ids.
    private func readContext() async {
        errorMessage = nil
        do {
            async let infosTask = api.fetchAppInfos(appID: appID)
            async let versionsTask = api.fetchVersions(appID: appID, platform: nil)

            let infos = try await infosTask
            let editableInfoStates: Set<String> = ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "WAITING_FOR_REVIEW", "IN_REVIEW"]
            let info = infos.first { editableInfoStates.contains($0.attributes.appStoreState ?? "") } ?? infos.first
            var titles: [String: (name: String, subtitle: String)] = [:]
            if let info {
                let localizations = try await api.fetchAppInfoLocalizations(appInfoID: info.id)
                for loc in localizations {
                    titles[loc.attributes.locale] = (loc.attributes.name ?? "", loc.attributes.subtitle ?? "")
                }
            }

            let versions = AppPlatform.versions(try await versionsTask, preferring: tracker.preferredPlatform?())
            let editableStates: Set<String> = ["PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED"]
            let editable = versions.first { editableStates.contains($0.attributes.appVersionState ?? "") }
            var localizationIDs: [String: String] = [:]
            if let editable {
                let localizations = try await api.fetchLocalizations(versionID: editable.id)
                localizationIDs = Dictionary(localizations.map { ($0.attributes.locale, $0.id) }, uniquingKeysWith: { a, _ in a })
            }

            try Task.checkCancellation()
            self.titles = titles
            editableVersion = editable
            editableLocalizationIDs = localizationIDs
            hasLoadedContext = true
        } catch {
            // Replaced by a newer load, which reports for itself.
            guard !Task.isCancelled else { return }
            errorMessage = "Couldn't read title/subtitle: \(error.localizedDescription)"
        }
    }

    // MARK: - Verdicts

    private static func key(_ locale: String, _ term: String) -> String { "\(locale)|\(term.lowercased())" }

    func assessment(for term: String, locale: String? = nil) -> KeywordAssessment {
        let locale = locale ?? self.locale
        if let manual = manualVerdicts[Self.key(locale, term)] {
            let auto = ASOScoring.verdict(rank: tracker.rank(forTerm: term), inUseSince: firstSeen(term: term, locale: locale))
            return KeywordAssessment(verdict: manual, reason: "Marked by you. Suggested: \(auto.verdict.label) — \(auto.reason)", isManual: true)
        }
        return ASOScoring.verdict(rank: tracker.rank(forTerm: term), inUseSince: firstSeen(term: term, locale: locale))
    }

    /// nil clears the manual verdict and goes back to the suggestion.
    func setVerdict(_ verdict: KeywordVerdict?, for term: String) {
        manualVerdicts[Self.key(locale, term)] = verdict
        Self.save(manualVerdicts, key: Self.verdictsKey(appID))
    }

    /// When the term first appeared in this locale's keyword field, per the version history.
    func firstSeen(term: String, locale: String) -> Date? {
        let needle = term.lowercased()
        return snapshots
            .filter { $0.locale == locale && ASOViewModel.parseTerms($0.field).contains { $0.lowercased() == needle } }
            .compactMap(\.createdDate)
            .min()
    }

    /// Verdict counts for the terms in the current keyword field.
    var fieldVerdictCounts: [KeywordVerdict: Int] {
        var counts: [KeywordVerdict: Int] = [:]
        for term in ASOViewModel.parseTerms(currentField) {
            counts[assessment(for: term).verdict, default: 0] += 1
        }
        return counts
    }

    // MARK: - Opportunities

    /// Every tracked keyword and every loaded suggestion for this locale, best opportunity first.
    var opportunities: [OpportunityRow] {
        var seen = Set<String>()
        var rows: [OpportunityRow] = []
        let tracked = tracker.keywords.map(\.term)
        let suggested = tracker.suggestions.map(\.term)
        for (term, isTracked) in tracked.map({ ($0, true) }) + suggested.map({ ($0, false) }) {
            let key = term.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let rank = tracker.rank(forTerm: term)
            let scored = ASOScoring.opportunity(rank: rank)
            rows.append(OpportunityRow(
                term: term,
                isTracked: isTracked,
                opportunity: scored?.score,
                reason: scored?.reason ?? (rank == nil ? "Not measured yet — check ranks first" : "No popularity data in this market"),
                rank: rank
            ))
        }
        return rows.sorted { ($0.opportunity ?? -1) > ($1.opportunity ?? -1) }
    }

    // MARK: - Plan

    /// Whether a term goes into the keyword-field plan. Default: everything tracked that isn't
    /// judged Bad, plus suggestions scoring 50+. The user's checkbox wins over the default.
    func isInPlan(_ row: OpportunityRow) -> Bool {
        if let override = planOverrides[Self.key(locale, row.term)] { return override }
        let verdict = assessment(for: row.term).verdict
        if verdict == .bad { return false }
        return row.isTracked || (row.opportunity ?? 0) >= 50
    }

    func setInPlan(_ included: Bool, term: String) {
        planOverrides[Self.key(locale, term)] = included
        Self.save(planOverrides, key: Self.planKey(appID))
    }

    func resetPlan() {
        planOverrides = planOverrides.filter { !$0.key.hasPrefix("\(locale)|") }
        Self.save(planOverrides, key: Self.planKey(appID))
    }

    var plan: KeywordFieldBuilder.Plan {
        let rows = opportunities.filter(isInPlan)
        let candidates = rows.map { row -> KeywordFieldBuilder.Candidate in
            let verdict = assessment(for: row.term).verdict
            // Unmeasured terms still count, just modestly; Great ones are always kept.
            var weight = Double(row.opportunity ?? 25)
            if verdict == .great { weight += 40 }
            if verdict == .good { weight += 15 }
            return .init(term: row.term, weight: max(weight, 1), pinned: verdict == .great)
        }
        let excluded = Set(manualVerdicts
            .filter { $0.key.hasPrefix("\(locale)|") && $0.value == .bad }
            .flatMap { KeywordFieldBuilder.tokens(in: String($0.key.dropFirst(locale.count + 1)), locale: locale) })
        return KeywordFieldBuilder.build(
            candidates: candidates,
            title: title,
            subtitle: subtitle,
            appName: tracker.appName,
            locale: locale,
            excludedWords: excluded
        )
    }

    // MARK: - Apply

    /// Writes `field` into the editable version's keyword field for the current locale.
    func apply(field: String) async {
        let locale = self.locale
        guard let localizationID = editableLocalizationIDs[locale] else {
            errorMessage = "No editable version for \(locale). Create a new version in App Store Connect first."
            return
        }
        isApplying = true
        errorMessage = nil
        message = nil
        defer { isApplying = false }
        do {
            try await api.patchVersionLocalization(localizationID: localizationID, attributes: ["keywords": field])
            onKeywordsSaved?(localizationID, field)
            await tracker.loadStoreKeywords(force: true)
            // Track any new words so their ranks start building history right away.
            let newWords = ASOViewModel.parseTerms(field).filter { word in
                !tracker.keywords.contains { $0.term.lowercased() == word.lowercased() }
            }
            if !newWords.isEmpty { tracker.addKeywords(from: newWords.joined(separator: ","), to: locale) }
            hasLoadedHistory = false
            message = "Saved to version \(editableVersion?.attributes.versionString ?? "")'s \(locale) keywords. It goes live when that version is approved."
        } catch {
            errorMessage = "Couldn't save keywords: \(error.localizedDescription)"
        }
    }

    // MARK: - History

    func loadHistoryIfNeeded() async {
        guard !hasLoadedHistory else { return }
        if let historyTask { return await historyTask.value }
        await loadHistory()
    }

    /// Reads the keyword field of the newest versions (all localizations) from App Store Connect.
    /// Runs outside the calling view's task, like `loadContext`.
    func loadHistory(maxVersions: Int = 12) async {
        historyTask?.cancel()
        let task = Task { await readHistory(maxVersions: maxVersions) }
        historyTask = task
        await task.value
        if historyTask == task { historyTask = nil }
    }

    private func readHistory(maxVersions: Int) async {
        do {
            let versions = AppPlatform.versions(try await api.fetchVersions(appID: appID, platform: nil), preferring: tracker.preferredPlatform?())
                .sorted { $0.attributes.versionString.compare($1.attributes.versionString, options: .numeric) == .orderedDescending }
                .prefix(maxVersions)
            var collected: [VersionKeywordSnapshot] = []
            for version in versions {
                let localizations = try await api.fetchLocalizations(versionID: version.id)
                let created = version.attributes.createdDate.flatMap(Self.parseDate)
                for loc in localizations {
                    collected.append(VersionKeywordSnapshot(
                        versionID: version.id,
                        versionString: version.attributes.versionString,
                        state: version.attributes.appVersionState,
                        createdDate: created,
                        locale: loc.attributes.locale,
                        field: (loc.attributes.keywords ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    ))
                }
            }
            try Task.checkCancellation()
            snapshots = collected
            hasLoadedHistory = true
            Self.save(snapshots, key: Self.historyKey(appID))
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = "Couldn't read version history: \(error.localizedDescription)"
        }
    }

    /// This locale's snapshots, newest version first.
    var localeHistory: [VersionKeywordSnapshot] {
        snapshots
            .filter { $0.locale == locale }
            .sorted { $0.versionString.compare($1.versionString, options: .numeric) == .orderedDescending }
    }

    /// The period a version was the newest one: its creation until the next version's creation.
    func period(of snapshot: VersionKeywordSnapshot) -> DateInterval? {
        let history = localeHistory
        guard let index = history.firstIndex(of: snapshot), let start = snapshot.createdDate else { return nil }
        let end = index > 0 ? (history[index - 1].createdDate ?? Date()) : Date()
        return end > start ? DateInterval(start: start, end: end) : nil
    }

    func compare(older: VersionKeywordSnapshot, newer: VersionKeywordSnapshot) -> [KeywordVersionChange] {
        let region = tracker.region
        return VersionComparison.compare(
            older: older,
            newer: newer,
            olderPeriod: period(of: older),
            newerPeriod: period(of: newer),
            history: { term in self.tracker.ranks[ASOViewModel.rankKey(region: region, term: term)]?.history ?? [] }
        )
    }

    // MARK: - Persistence

    private static func verdictsKey(_ appID: String) -> String { "asoVerdicts_\(appID)" }
    private static func planKey(_ appID: String) -> String { "asoPlanOverrides_\(appID)" }
    private static func historyKey(_ appID: String) -> String { "asoVersionHistory_\(appID)" }

    private static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    private static let isoParser: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static func parseDate(_ string: String) -> Date? {
        isoParser.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }
}
