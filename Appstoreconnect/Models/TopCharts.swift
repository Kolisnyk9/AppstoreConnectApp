import Foundation

// MARK: - Domain

/// One of the three charts every App Store category publishes. The raw values are Apple's own
/// chart ids: the endpoint keys its lists by them, and unlike the titles they aren't localized.
nonisolated enum ChartKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case free = "27"
    case paid = "30"
    case grossing = "38"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .free: return "Top Free"
        case .paid: return "Top Paid"
        case .grossing: return "Top Grossing"
        }
    }

    /// Free and paid before grossing — an app sits on exactly one of the first two, and that's
    /// the chart people mean by "category ranking".
    var order: Int {
        switch self {
        case .free: return 0
        case .paid: return 1
        case .grossing: return 2
        }
    }
}

/// A category as one storefront names it. `id` is Apple's genre id, the same everywhere; `name`
/// comes back in the storefront's own language.
nonisolated struct StoreGenre: Codable, Sendable, Hashable, Identifiable {
    let id: Int
    let name: String

    /// The storefront-wide chart, which Apple models as just another genre.
    static let overallID = 36
    static let overall = StoreGenre(id: overallID, name: "Overall")

    var isOverall: Bool { id == Self.overallID }
}

/// Where the app sits on one chart of one category, in one storefront.
nonisolated struct CategoryStanding: Codable, Sendable, Hashable, Identifiable {
    let genre: StoreGenre
    let chart: ChartKind
    let position: Int
    var previousPosition: Int?

    var id: String { "\(genre.id)|\(chart.rawValue)" }

    /// Positive = climbed the chart since the previous check.
    var change: Int? {
        guard let previousPosition else { return nil }
        let delta = previousPosition - position
        return delta == 0 ? nil : delta
    }
}

/// Every chart placement the app has in one storefront, as of one check.
nonisolated struct CategoryRanking: Codable, Sendable {
    /// Only the charts the app actually placed in. An app is either free or paid, so listing the
    /// chart it can't appear on at all would be noise.
    var standings: [CategoryStanding]
    /// Every category that was looked at, so one the app didn't place in can still be named.
    var genres: [StoreGenre]
    var checkedAt: Date

    /// Categories checked without a placement on any of their charts.
    var unrankedGenres: [StoreGenre] {
        let ranked = Set(standings.map(\.genre.id))
        return genres.filter { !ranked.contains($0.id) }
    }
}

/// One category's charts, with the genre as the storefront actually named it.
nonisolated struct CategoryChartResult: Sendable {
    let genre: StoreGenre
    let standings: [CategoryStanding]
}

// MARK: - Fetching

/// Reads the App Store's top charts — the ranked lists behind a category's "Top Free", "Top Paid"
/// and "Top Grossing" tabs — and reports where one app sits in them.
nonisolated enum TopCharts {
    /// How deep Apple publishes each chart. Past this an app simply isn't charting.
    static let depth = 200

    /// At most this many of the app's own categories are charted, plus the storefront-wide one.
    /// Apps carry a primary and a secondary category; the cap is only a guard against surprises.
    private static let maxCategories = 3

    /// Charts are only readable for storefronts we have a numeric id for — the endpoint answers
    /// with a web page, not data, unless it's told which store to serve.
    static func isSupported(region: String) -> Bool {
        StorefrontID.map[region.uppercased()] != nil
    }

    /// The categories the app is listed in, named as this storefront names them, plus the
    /// storefront-wide chart. Empty when the app can't be looked up there.
    static func genres(trackID: Int, region: String) async -> [StoreGenre] {
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        components?.queryItems = [
            URLQueryItem(name: "id", value: String(trackID)),
            URLQueryItem(name: "country", value: region.lowercased()),
        ]
        guard let url = components?.url,
              let data = await StoreHTTP.get(url, headers: ["Accept": "application/json"]),
              let result = try? JSONDecoder().decode(ITunesLookupResponse.self, from: data).results.first
        else { return [] }

        // The two arrays come back in step: ids are stable, names are in the storefront's language.
        let names = result.genres ?? []
        let categories = (result.genreIds ?? []).enumerated().compactMap { index, raw -> StoreGenre? in
            guard let id = Int(raw), id != StoreGenre.overallID else { return nil }
            return StoreGenre(id: id, name: names.indices.contains(index) ? names[index] : "Category \(id)")
        }
        return Array(categories.prefix(maxCategories)) + [.overall]
    }

    /// Reads one category's charts in one storefront and reports every placement of `trackID`.
    /// nil means the storefront couldn't be read at all, which is different from not charting.
    static func charts(for genre: StoreGenre, region: String, trackID: Int) async -> CategoryChartResult? {
        guard let storefront = StorefrontID.map[region.uppercased()] else { return nil }
        var components = URLComponents(string: "https://itunes.apple.com/WebObjects/MZStore.woa/wa/viewTop")
        components?.queryItems = [
            URLQueryItem(name: "genreId", value: String(genre.id)),
            // Any chart id works here: the response carries all three whichever one is asked for.
            URLQueryItem(name: "popId", value: ChartKind.free.rawValue),
        ]
        guard let url = components?.url,
              let data = await StoreHTTP.get(url, headers: [
                  "X-Apple-Store-Front": "\(storefront),29",
                  "User-Agent": "iTunes/12.11 (Macintosh; OS X 10.15.7)",
              ]),
              let page = try? JSONDecoder()
                  .decode(TopChartsResponse.self, from: data)
                  .pageData.segmentedControl.segments.first?.pageData
        else { return nil }

        // The response names the genre in the storefront's language — better than whatever the
        // lookup gave us. "Overall" is our own label, so it stays.
        let resolved: StoreGenre
        if genre.isOverall {
            resolved = genre
        } else if let reported = page.genre, let id = Int(reported.id) {
            resolved = StoreGenre(id: id, name: reported.name)
        } else {
            resolved = genre
        }

        let needle = String(trackID)
        let standings = page.topCharts.compactMap { chart -> CategoryStanding? in
            guard let kind = ChartKind(rawValue: chart.id),
                  // Apple pads some charts past 200; only the published depth counts as ranking.
                  let index = chart.adamIds.prefix(depth).firstIndex(of: needle)
            else { return nil }
            return CategoryStanding(genre: resolved, chart: kind, position: index + 1)
        }
        return CategoryChartResult(genre: resolved, standings: standings)
    }
}

/// The chart page the App Store app itself loads. Only the ranked id lists are decoded — the
/// bulk of the payload is artwork and copy for rendering the page, which we don't need.
private nonisolated struct TopChartsResponse: Decodable, Sendable {
    let pageData: PageData

    struct PageData: Decodable, Sendable {
        let segmentedControl: SegmentedControl
    }

    struct SegmentedControl: Decodable, Sendable {
        let segments: [Segment]
    }

    struct Segment: Decodable, Sendable {
        let pageData: ChartPage
    }

    struct ChartPage: Decodable, Sendable {
        let topCharts: [Chart]
        let genre: Genre?
    }

    struct Chart: Decodable, Sendable {
        /// Apple's chart id — see `ChartKind`.
        let id: String
        /// App ids in rank order, best first.
        let adamIds: [String]
    }

    struct Genre: Decodable, Sendable {
        let id: String
        let name: String
    }
}

// MARK: - Shared transport

/// Apple's public store endpoints answer a burst of requests with 403/429, so every call backs
/// off and retries a few times before reporting failure.
nonisolated enum StoreHTTP {
    private static let backoff: [UInt64] = [2, 5, 12]

    /// The response body, or nil if the request couldn't be completed.
    static func get(_ url: URL, headers: [String: String]) async -> Data? {
        var request = URLRequest(url: url)
        for (field, value) in headers {
            request.setValue(value, forHTTPHeaderField: field)
        }

        for attempt in 0...backoff.count {
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 429 || status == 403 || status >= 500 {
                    if attempt == backoff.count { return nil }
                    try? await Task.sleep(nanoseconds: backoff[attempt] * 1_000_000_000)
                    continue
                }
                return status == 200 ? data : nil
            } catch {
                if attempt == backoff.count { return nil }
                try? await Task.sleep(nanoseconds: backoff[attempt] * 1_000_000_000)
            }
        }
        return nil
    }
}
