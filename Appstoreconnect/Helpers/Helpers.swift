import SwiftUI

// MARK: - LocaleHelper

enum LocaleHelper {
    private static let languageToRegion: [String: String] = [
        "ca": "ES", "cs": "CZ", "da": "DK", "el": "GR", "fi": "FI",
        "he": "IL", "hi": "IN", "hr": "HR", "hu": "HU", "id": "ID",
        "it": "IT", "ja": "JP", "ko": "KR", "ms": "MY", "no": "NO",
        "pl": "PL", "ro": "RO", "ru": "RU", "sk": "SK", "sv": "SE",
        "th": "TH", "tr": "TR", "uk": "UA", "vi": "VN",
    ]

    static func flagEmoji(for localeCode: String) -> String {
        let regionCode: String
        if let region = Locale(identifier: localeCode).region?.identifier {
            regionCode = region
        } else if let mapped = languageToRegion[localeCode.lowercased()] {
            regionCode = mapped
        } else {
            return "🌐"
        }

        let base: UInt32 = 127397
        let flag = regionCode.uppercased().unicodeScalars.compactMap {
            UnicodeScalar(base + $0.value)
        }.map { String($0) }.joined()

        return flag.isEmpty ? "🌐" : flag
    }

    /// Language-only or script-only locales that carry no region of their own but do have an
    /// obvious storefront where their keywords compete.
    private static let localeToStorefront: [String: String] = [
        "zh-Hans": "CN", "zh-Hant": "TW", "es-419": "MX", "en-001": "US",
    ]

    /// The App Store storefront (alpha-2) a localization's keywords are ranked in, if there's
    /// an unambiguous one. Used to pick a sensible default region per localization.
    static func storefront(for localeCode: String) -> String? {
        if let special = localeToStorefront[localeCode] { return special }
        let candidate = Locale(identifier: localeCode).region?.identifier
            ?? languageToRegion[localeCode.lowercased()]
        guard let candidate else { return nil }
        let region = candidate.uppercased()
        return TerritoryHelper.storefronts.contains(region) ? region : nil
    }

    static func displayName(for localeCode: String) -> String {
        let locale = Locale(identifier: "en_US")
        return locale.localizedString(forIdentifier: localeCode) ?? localeCode
    }

    static let appStoreLocales: [String] = [
        "ar-SA", "bn-BD", "ca", "cs", "da", "de-DE", "el", "en-AU", "en-CA", "en-GB",
        "en-US", "es-ES", "es-MX", "fi", "fr-CA", "fr-FR", "gu-IN", "he", "hi", "hr",
        "hu", "id", "it", "ja", "kn-IN", "ko", "ml-IN", "mr-IN", "ms", "nl-NL",
        "no", "or-IN", "pa-IN", "pl", "pt-BR", "pt-PT", "ro", "ru", "sk", "sl-SI",
        "sv", "ta-IN", "te-IN", "th", "tr", "uk", "ur-PK", "vi", "zh-Hans", "zh-Hant",
    ]

    static func versionStateLabel(_ state: String?) -> String {
        guard let state else { return "Unknown" }
        switch state {
        case "PREPARE_FOR_SUBMISSION": return "Prepare for Submission"
        case "WAITING_FOR_REVIEW": return "Waiting for Review"
        case "IN_REVIEW": return "In Review"
        case "DEVELOPER_REJECTED": return "Developer Rejected"
        case "REJECTED": return "Rejected"
        case "METADATA_REJECTED": return "Metadata Rejected"
        case "INVALID_BINARY": return "Invalid Binary"
        case "READY_FOR_DISTRIBUTION": return "Ready for Distribution"
        case "PENDING_DEVELOPER_RELEASE": return "Pending Developer Release"
        case "PROCESSING_FOR_DISTRIBUTION": return "Processing"
        case "READY_FOR_REVIEW": return "Ready for Review"
        case "DEVELOPER_REMOVED_FROM_SALE": return "Removed from Sale"
        case "REPLACED_WITH_NEW_VERSION": return "Replaced"
        default: return state.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }
}

// MARK: - TerritoryHelper

/// Maps App Store Connect territory codes (ISO 3166-1 alpha-3, e.g. "USA") to flags and country names.
enum TerritoryHelper {
    /// alpha-3 → alpha-2 for the App Store storefronts.
    private static let alpha3ToAlpha2: [String: String] = [
        "AFG": "AF", "AGO": "AO", "AIA": "AI", "ALB": "AL", "AND": "AD", "ARE": "AE",
        "ARG": "AR", "ARM": "AM", "ATG": "AG", "AUS": "AU", "AUT": "AT", "AZE": "AZ",
        "BDI": "BI", "BEL": "BE", "BEN": "BJ", "BFA": "BF", "BGR": "BG", "BHR": "BH",
        "BHS": "BS", "BIH": "BA", "BLR": "BY", "BLZ": "BZ", "BMU": "BM", "BOL": "BO",
        "BRA": "BR", "BRB": "BB", "BRN": "BN", "BTN": "BT", "BWA": "BW", "CAF": "CF",
        "CAN": "CA", "CHE": "CH", "CHL": "CL", "CHN": "CN", "CIV": "CI", "CMR": "CM",
        "COD": "CD", "COG": "CG", "COL": "CO", "CPV": "CV", "CRI": "CR", "CYM": "KY",
        "CYP": "CY", "CZE": "CZ", "DEU": "DE", "DMA": "DM", "DNK": "DK", "DOM": "DO",
        "DZA": "DZ", "ECU": "EC", "EGY": "EG", "ESP": "ES", "EST": "EE", "FIN": "FI",
        "FJI": "FJ", "FRA": "FR", "FSM": "FM", "GAB": "GA", "GBR": "GB", "GEO": "GE",
        "GGY": "GG", "GHA": "GH", "GIN": "GN", "GMB": "GM", "GNB": "GW", "GNQ": "GQ",
        "GRC": "GR", "GRD": "GD", "GTM": "GT", "GUY": "GY", "HKG": "HK", "HND": "HN",
        "HRV": "HR", "HUN": "HU", "IDN": "ID", "IND": "IN", "IRL": "IE", "IRQ": "IQ",
        "ISL": "IS", "ISR": "IL", "ITA": "IT", "JAM": "JM", "JEY": "JE", "JOR": "JO",
        "JPN": "JP", "KAZ": "KZ", "KEN": "KE", "KGZ": "KG", "KHM": "KH", "KNA": "KN",
        "KOR": "KR", "KWT": "KW", "LAO": "LA", "LBN": "LB", "LBR": "LR", "LBY": "LY",
        "LCA": "LC", "LIE": "LI", "LKA": "LK", "LTU": "LT", "LUX": "LU", "LVA": "LV",
        "MAC": "MO", "MAR": "MA", "MCO": "MC", "MDA": "MD", "MDG": "MG", "MDV": "MV", "MEX": "MX",
        "MKD": "MK", "MLI": "ML", "MLT": "MT", "MMR": "MM", "MNE": "ME", "MNG": "MN",
        "MOZ": "MZ", "MRT": "MR", "MSR": "MS", "MUS": "MU", "MWI": "MW", "MYS": "MY",
        "NAM": "NA", "NER": "NE", "NGA": "NG", "NIC": "NI", "NLD": "NL", "NOR": "NO",
        "NPL": "NP", "NRU": "NR", "NZL": "NZ", "OMN": "OM", "PAK": "PK", "PAN": "PA",
        "PER": "PE", "PHL": "PH", "PLW": "PW", "PNG": "PG", "POL": "PL", "PRT": "PT",
        "PRY": "PY", "QAT": "QA", "ROU": "RO", "RUS": "RU", "RWA": "RW", "SAU": "SA",
        "SEN": "SN", "SGP": "SG", "SLB": "SB", "SLE": "SL", "SLV": "SV", "SRB": "RS",
        "STP": "ST", "SUR": "SR", "SVK": "SK", "SVN": "SI", "SWE": "SE", "SWZ": "SZ",
        "SYC": "SC", "TCA": "TC", "TCD": "TD", "THA": "TH", "TJK": "TJ", "TKM": "TM",
        "TON": "TO", "TTO": "TT", "TUN": "TN", "TUR": "TR", "TWN": "TW", "TZA": "TZ",
        "UGA": "UG", "UKR": "UA", "URY": "UY", "USA": "US", "UZB": "UZ", "VCT": "VC",
        "VEN": "VE", "VGB": "VG", "VNM": "VN", "VUT": "VU", "YEM": "YE", "ZAF": "ZA",
        "ZMB": "ZM", "ZWE": "ZW",
    ]

    /// ISO 3166-1 alpha-3 territory (e.g. "USA") → alpha-2 region code (e.g. "US").
    static func regionCode(for territory: String) -> String? {
        alpha3ToAlpha2[territory.uppercased()]
    }

    /// Canonical list of App Store storefronts (alpha-2, uppercase) we poll for ratings.
    /// Kept complete and independent of the alpha-3 map so no storefront with ratings is missed.
    /// `nonisolated` so background lookups can read it without hopping to the main actor.
    nonisolated static let storefronts: [String] = [
        "AE", "AG", "AI", "AL", "AM", "AO", "AR", "AT", "AU", "AZ",
        "BB", "BE", "BF", "BG", "BH", "BJ", "BM", "BN", "BO", "BR",
        "BS", "BT", "BW", "BY", "BZ", "CA", "CD", "CG", "CH", "CI",
        "CL", "CM", "CN", "CO", "CR", "CV", "CY", "CZ", "DE", "DK",
        "DM", "DO", "DZ", "EC", "EE", "EG", "ES", "FI", "FJ", "FM",
        "FR", "GA", "GB", "GD", "GE", "GH", "GM", "GN", "GQ", "GR",
        "GT", "GW", "GY", "HK", "HN", "HR", "HU", "ID", "IE", "IL",
        "IN", "IQ", "IS", "IT", "JM", "JO", "JP", "KE", "KG", "KH",
        "KN", "KR", "KW", "KY", "KZ", "LA", "LB", "LC", "LI", "LK",
        "LR", "LT", "LU", "LV", "LY", "MA", "MD", "ME", "MG", "MK",
        "ML", "MM", "MN", "MO", "MR", "MS", "MT", "MU", "MV", "MW",
        "MX", "MY", "MZ", "NA", "NE", "NG", "NI", "NL", "NO", "NP",
        "NR", "NZ", "OM", "PA", "PE", "PG", "PH", "PK", "PL", "PT",
        "PW", "PY", "QA", "RO", "RS", "RU", "RW", "SA", "SB", "SC",
        "SE", "SG", "SI", "SK", "SL", "SN", "SR", "ST", "SV", "SZ",
        "TC", "TD", "TH", "TJ", "TM", "TN", "TO", "TR", "TT", "TW",
        "TZ", "UA", "UG", "US", "UY", "UZ", "VC", "VE", "VG", "VN",
        "VU", "YE", "ZA", "ZM", "ZW",
    ]

    static func flagEmoji(for territory: String) -> String {
        guard let region = regionCode(for: territory) else { return "🌐" }
        return flagEmoji(forRegion: region)
    }

    static func countryName(for territory: String) -> String {
        guard let region = regionCode(for: territory) else { return territory }
        return countryName(forRegion: region)
    }

    static func flagEmoji(forRegion region: String) -> String {
        let base: UInt32 = 127397
        let flag = region.uppercased().unicodeScalars.compactMap {
            UnicodeScalar(base + $0.value)
        }.map { String($0) }.joined()
        return flag.isEmpty ? "🌐" : flag
    }

    static func countryName(forRegion region: String) -> String {
        Locale(identifier: "en_US").localizedString(forRegionCode: region.uppercased()) ?? region.uppercased()
    }
}

// MARK: - AvatarView

struct AvatarView: View {
    let name: String
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: gradientColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: size, height: size)

            Text(initials)
                .font(.system(size: size * 0.38, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
    }

    private var initials: String {
        let parts = name.split(separator: " ")
        if parts.count >= 2 {
            return "\(parts[0].prefix(1))\(parts[1].prefix(1))".uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }

    private var gradientColors: [Color] {
        let hash = abs(name.hashValue)
        let hue1 = Double(hash % 360) / 360.0
        let hue2 = (hue1 + 0.15).truncatingRemainder(dividingBy: 1.0)
        return [
            Color(hue: hue1, saturation: 0.65, brightness: 0.75),
            Color(hue: hue2, saturation: 0.55, brightness: 0.65),
        ]
    }
}
