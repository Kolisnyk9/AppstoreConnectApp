import Foundation

// Pure ASO logic, no networking: how good a keyword opportunity is, how a keyword in use is
// performing, and how to pack the 100-character keyword field. Inputs are the measurements the
// rank tracker already stores (position, popularity, difficulty), so everything here is
// recomputable and testable without hitting Apple.

// MARK: - Verdicts

/// How a keyword is doing. Suggested automatically from its measurements; the user can override.
enum KeywordVerdict: String, Codable, CaseIterable, Identifiable, Sendable {
    case great, good, weak, bad, tooNew, unchecked
    var id: String { rawValue }

    var label: String {
        switch self {
        case .great: return "Great"
        case .good: return "Good"
        case .weak: return "Weak"
        case .bad: return "Bad"
        case .tooNew: return "Too new"
        case .unchecked: return "Unchecked"
        }
    }

    var icon: String {
        switch self {
        case .great: return "star.fill"
        case .good: return "hand.thumbsup.fill"
        case .weak: return "minus.circle"
        case .bad: return "hand.thumbsdown.fill"
        case .tooNew: return "hourglass"
        case .unchecked: return "questionmark"
        }
    }

    /// Verdicts a person can assign by hand.
    static let assignable: [KeywordVerdict] = [.great, .good, .weak, .bad]
}

struct KeywordAssessment: Sendable {
    let verdict: KeywordVerdict
    let reason: String
    /// True when the user set the verdict rather than the heuristic.
    let isManual: Bool
}

enum ASOScoring {
    /// Days Apple typically needs before a newly added keyword's rank settles.
    static let settleDays: Double = 7

    /// Heuristic verdict for a keyword that's in use (in the keyword field or tracked).
    static func verdict(rank: KeywordRank?, inUseSince: Date?) -> KeywordAssessment {
        guard let rank else {
            return .init(verdict: .unchecked, reason: "Not checked in this market yet.", isManual: false)
        }
        if let since = inUseSince, Date().timeIntervalSince(since) < settleDays * 86_400 {
            return .init(verdict: .tooNew, reason: "Added recently. Ranks usually settle 1–2 weeks after a keyword goes live.", isManual: false)
        }
        let pop = rank.popularity ?? 0
        switch rank.position {
        case let p? where p <= 3:
            return .init(verdict: .great, reason: "Top 3\(pop >= 35 ? " for a well-searched term" : ""). Keep it.", isManual: false)
        case let p? where p <= 10 && pop >= 35:
            return .init(verdict: .great, reason: "Top 10 for a term people search (popularity \(pop)).", isManual: false)
        case let p? where p <= 10:
            return .init(verdict: .good, reason: "Top 10, but few people search it (popularity \(pop)).", isManual: false)
        case let p? where p <= 30 && pop >= 25:
            return .init(verdict: .good, reason: "#\(p): within reach of the top 10 for a searched term.", isManual: false)
        default:
            break
        }
        if pop < 15 {
            return .init(verdict: .bad, reason: "Almost nobody searches it (popularity \(pop)). The characters are better spent elsewhere.", isManual: false)
        }
        guard let p = rank.position, p <= 100 else {
            return .init(verdict: .bad, reason: "Not in the top \(rank.position == nil ? ASOViewModel.searchDepth : 100) results. Hard to win as it stands.", isManual: false)
        }
        return .init(verdict: .weak, reason: "#\(p). Keep it only if it's central to the app; otherwise swap it for a better opportunity.", isManual: false)
    }

    /// 0–100: how worthwhile it is to target a term. High popularity, beatable competition, and
    /// "striking distance" positions (11–30) score highest; terms already at #1–3 score low
    /// because there's little left to gain.
    static func opportunity(rank: KeywordRank?) -> (score: Int, reason: String)? {
        guard let rank, let popularity = rank.popularity else { return nil }
        let difficulty = Double(rank.difficulty ?? 50)
        let positionFactor: Double
        let positionNote: String
        switch rank.position {
        case nil: positionFactor = 0.75; positionNote = "not ranking yet"
        case let p? where p <= 3: positionFactor = 0.35; positionNote = "already #\(p)"
        case let p? where p <= 10: positionFactor = 0.7; positionNote = "#\(p), room to climb"
        case let p? where p <= 30: positionFactor = 1.0; positionNote = "#\(p), striking distance"
        case let p? where p <= 60: positionFactor = 0.9; positionNote = "#\(p)"
        case let p?: positionFactor = 0.8; positionNote = "#\(p)"
        }
        let raw = Double(popularity) * (1 - 0.55 * difficulty / 100) * positionFactor * 1.4
        let score = Int(min(100, max(0, raw)).rounded())

        let popWord = popularity >= 60 ? "high popularity" : popularity >= 30 ? "medium popularity" : "low popularity"
        let diffWord = difficulty >= 70 ? "strong competitors" : difficulty >= 40 ? "moderate competition" : "weak competition"
        return (score, "\(popWord), \(diffWord), \(positionNote)")
    }
}

// MARK: - Keyword field builder

/// Packs the 100-character keyword field the way Apple indexes it: single words, comma-separated,
/// no spaces, nothing that's already in the title or subtitle, no plural/singular duplicates.
/// Apple combines words across title, subtitle and keywords, so phrases are split into words and
/// a phrase counts as covered when all its words appear somewhere.
enum KeywordFieldBuilder {
    struct Candidate: Sendable {
        let term: String
        let weight: Double
        var pinned = false
    }

    struct PlannedWord: Identifiable, Sendable, Hashable {
        var id: String { word }
        let word: String
        let weight: Double
        let pinned: Bool
        /// Candidate phrases this word helps cover.
        let sources: [String]
    }

    struct Skipped: Identifiable, Sendable, Hashable {
        var id: String { word }
        let word: String
        let reason: String
    }

    struct Plan: Sendable {
        let field: String
        let words: [PlannedWord]
        /// Good words that didn't fit in the remaining characters.
        let leftOut: [PlannedWord]
        let skipped: [Skipped]
        let coveredPhrases: [String]
        let uncoveredPhrases: [String]
        var length: Int { field.count }
    }

    static func build(
        candidates: [Candidate],
        title: String,
        subtitle: String,
        appName: String,
        locale: String,
        excludedWords: Set<String>,
        limit: Int = ASOViewModel.keywordFieldLimit
    ) -> Plan {
        let alreadyIndexed = Set(tokens(in: title, locale: locale) + tokens(in: subtitle, locale: locale) + tokens(in: appName, locale: locale))
        let stop = stopwords(for: locale)
        let plurals = usesLatinPlurals(locale)
        /// "day" is covered by "days" in the subtitle and vice versa — Apple matches both forms.
        func isIndexed(_ word: String, in set: Set<String>) -> Bool {
            if set.contains(word) { return true }
            guard plurals else { return false }
            return set.contains(word + "s") || set.contains(word + "es")
                || (word.hasSuffix("s") && set.contains(String(word.dropLast())))
                || (word.hasSuffix("es") && set.contains(String(word.dropLast(2))))
        }

        var weights: [String: Double] = [:]
        var pinned: Set<String> = []
        var sources: [String: [String]] = [:]
        var skipped: [String: String] = [:]

        for candidate in candidates {
            for word in tokens(in: candidate.term, locale: locale) {
                if stop.contains(word) { skipped[word] = "Filler word Apple ignores"; continue }
                if isIndexed(word, in: alreadyIndexed) { skipped[word] = "Already in the title or subtitle (Apple matches singular and plural), so it's indexed anyway"; continue }
                if excludedWords.contains(word) { skipped[word] = "You marked it Bad"; continue }
                weights[word, default: 0] += candidate.weight
                if candidate.pinned { pinned.insert(word) }
                if !(sources[word] ?? []).contains(candidate.term) { sources[word, default: []].append(candidate.term) }
            }
        }

        // Plural/singular: Apple matches both forms, so keep the shorter one and merge weights.
        if plurals {
            for word in weights.keys.sorted() {
                for plural in [word + "s", word + "es"] where weights[plural] != nil {
                    weights[word, default: 0] += weights[plural] ?? 0
                    if pinned.contains(plural) { pinned.insert(word) }
                    sources[word, default: []].append(contentsOf: sources[plural] ?? [])
                    weights[plural] = nil
                    skipped[plural] = "Apple also matches “\(word)”"
                }
            }
        }

        let all = weights.map { word, weight in
            PlannedWord(word: word, weight: weight, pinned: pinned.contains(word), sources: Array(Set(sources[word] ?? [])).sorted())
        }
        // Pinned first, then value per character (√ so short filler doesn't crowd out real terms).
        let ordered = all.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            let da = a.weight / Double(a.word.count + 1).squareRoot()
            let db = b.weight / Double(b.word.count + 1).squareRoot()
            return da != db ? da > db : a.word < b.word
        }

        var chosen: [PlannedWord] = []
        var leftOut: [PlannedWord] = []
        var used = 0
        for word in ordered {
            let cost = word.word.count + (chosen.isEmpty ? 0 : 1)
            if used + cost <= limit {
                chosen.append(word)
                used += cost
            } else {
                leftOut.append(word)
            }
        }

        let present = alreadyIndexed.union(chosen.map(\.word))
        var covered: [String] = []
        var uncovered: [String] = []
        for candidate in candidates {
            let needed = tokens(in: candidate.term, locale: locale).filter { !stop.contains($0) }
            guard !needed.isEmpty else { continue }
            let ok = needed.allSatisfy { isIndexed($0, in: present) }
            if ok { covered.append(candidate.term) } else { uncovered.append(candidate.term) }
        }

        return Plan(
            field: chosen.map(\.word).joined(separator: ","),
            words: chosen,
            leftOut: leftOut,
            skipped: skipped.map { Skipped(word: $0.key, reason: $0.value) }.sorted { $0.word < $1.word },
            coveredPhrases: covered,
            uncoveredPhrases: uncovered
        )
    }

    /// Words of a phrase as Apple would index them. Scripts written without spaces (CJK, Thai)
    /// keep the whole term, since splitting them by character would destroy the meaning.
    static func tokens(in text: String, locale: String) -> [String] {
        let lowered = text.lowercased(with: Locale(identifier: locale))
        if isUnspacedScript(lowered) {
            return lowered
                .split { $0 == "," || $0 == "，" || $0 == "、" || $0.isWhitespace }
                .map(String.init)
                .filter { !$0.isEmpty }
        }
        return lowered
            .split { !($0.isLetter || $0.isNumber) }
            .map(String.init)
            .filter { $0.count >= 2 || $0.allSatisfy(\.isNumber) }
    }

    /// Words currently in a keyword field.
    static func fieldWords(_ field: String, locale: String) -> Set<String> {
        Set(tokens(in: field, locale: locale))
    }

    private static func isUnspacedScript(_ text: String) -> Bool {
        text.unicodeScalars.contains { s in
            (0x3040...0x30FF).contains(s.value) || (0x4E00...0x9FFF).contains(s.value) ||
            (0xAC00...0xD7AF).contains(s.value) || (0x0E00...0x0E7F).contains(s.value)
        }
    }

    private static func usesLatinPlurals(_ locale: String) -> Bool {
        let language = locale.split(separator: "-").first.map(String.init) ?? locale
        return ["en", "es", "fr", "pt", "ca"].contains(language)
    }

    /// Words Apple ignores or that waste space, plus each language's most common articles and
    /// prepositions. Deliberately short: anything with search meaning stays.
    static func stopwords(for locale: String) -> Set<String> {
        let language = locale.split(separator: "-").first.map(String.init) ?? locale
        var words: Set<String> = ["app", "apps", "free", "the", "and", "for", "of", "to", "in", "on", "with", "a", "an", "or", "my", "your", "iphone", "ipad"]
        switch language {
        case "de": words.formUnion(["der", "die", "das", "und", "für", "mit", "von", "zu", "im", "ein", "eine", "kostenlos"])
        case "fr": words.formUnion(["le", "la", "les", "de", "des", "du", "et", "pour", "avec", "un", "une", "en", "gratuit"])
        case "es", "ca": words.formUnion(["el", "la", "los", "las", "de", "del", "y", "para", "con", "un", "una", "en", "gratis"])
        case "it": words.formUnion(["il", "lo", "la", "le", "di", "e", "per", "con", "un", "una", "gratis"])
        case "pt": words.formUnion(["o", "os", "as", "de", "do", "da", "e", "para", "com", "um", "uma", "grátis"])
        case "nl": words.formUnion(["de", "het", "een", "en", "voor", "met", "van", "gratis"])
        case "ru": words.formUnion(["и", "в", "на", "для", "с", "по", "бесплатно"])
        case "uk": words.formUnion(["і", "й", "та", "в", "у", "на", "для", "з", "безкоштовно"])
        case "pl": words.formUnion(["i", "w", "na", "dla", "z", "do", "darmowa"])
        case "tr": words.formUnion(["ve", "ile", "için", "bir", "ücretsiz"])
        default: break
        }
        return words
    }
}

// MARK: - Version history

/// The keyword field of one localization on one version, read from App Store Connect.
struct VersionKeywordSnapshot: Codable, Sendable, Identifiable, Hashable {
    var id: String { "\(versionID)|\(locale)" }
    let versionID: String
    let versionString: String
    let state: String?
    let createdDate: Date?
    let locale: String
    let field: String
}

/// How one keyword fared across two versions of the keyword field.
struct KeywordVersionChange: Identifiable, Sendable {
    enum Kind: String, Sendable { case added, removed, kept }
    var id: String { term }
    let term: String
    let kind: Kind
    /// Average position while each version was the newest, from recorded rank history.
    let averageBefore: Double?
    let averageAfter: Double?
    /// Positive = moved up.
    var delta: Double? {
        guard let before = averageBefore, let after = averageAfter else { return nil }
        return before - after
    }
}

enum VersionComparison {
    /// Words added, removed and kept between two fields, each with its average rank in the two
    /// periods. A "period" runs from a version's creation to the next version's creation: an
    /// approximation, because the API doesn't expose exact go-live dates.
    static func compare(
        older: VersionKeywordSnapshot,
        newer: VersionKeywordSnapshot,
        olderPeriod: DateInterval?,
        newerPeriod: DateInterval?,
        history: (String) -> [RankPoint]
    ) -> [KeywordVersionChange] {
        let before = Set(ASOViewModel.parseTerms(older.field).map { $0.lowercased() })
        let after = Set(ASOViewModel.parseTerms(newer.field).map { $0.lowercased() })

        func average(_ term: String, in period: DateInterval?) -> Double? {
            guard let period else { return nil }
            // Not ranking counts as just past the search depth, so dropping out still shows as a loss.
            let positions = history(term)
                .filter { period.contains($0.date) }
                .map { Double($0.position ?? ASOViewModel.searchDepth + 1) }
            guard !positions.isEmpty else { return nil }
            return positions.reduce(0, +) / Double(positions.count)
        }

        return before.union(after).sorted().map { term in
            let kind: KeywordVersionChange.Kind = before.contains(term) && after.contains(term) ? .kept : (after.contains(term) ? .added : .removed)
            return KeywordVersionChange(
                term: term,
                kind: kind,
                averageBefore: average(term, in: olderPeriod),
                averageAfter: average(term, in: newerPeriod)
            )
        }
    }
}
