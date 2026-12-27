import Foundation

struct LocalizationImport: Codable {
    var name: String?
    var subtitle: String?
    var keywords: String?
    var whatsNew: String?
    var description: String?
    var promotionalText: String?
    var supportUrl: String?
    var marketingUrl: String?
    var privacyPolicyUrl: String?
    var privacyChoicesUrl: String?

    var hasAnyField: Bool {
        name != nil || subtitle != nil || keywords != nil || whatsNew != nil || description != nil || promotionalText != nil || supportUrl != nil || marketingUrl != nil || privacyPolicyUrl != nil || privacyChoicesUrl != nil
    }

    var presentFieldNames: [String] {
        var fields: [String] = []
        if name != nil { fields.append("name") }
        if subtitle != nil { fields.append("subtitle") }
        if keywords != nil { fields.append("keywords") }
        if whatsNew != nil { fields.append("whatsNew") }
        if description != nil { fields.append("description") }
        if promotionalText != nil { fields.append("promotionalText") }
        if supportUrl != nil { fields.append("supportUrl") }
        if marketingUrl != nil { fields.append("marketingUrl") }
        if privacyPolicyUrl != nil { fields.append("privacyPolicyUrl") }
        if privacyChoicesUrl != nil { fields.append("privacyChoicesUrl") }
        return fields
    }
}

/// App-level settings that aren't per-locale: App Information (categories, content rights),
/// the version page (copyright, release) and the age rating.
/// Lives under the top-level `"app"` key. Unknown keys (`name`, `platform`, `version` written by
/// the metadata export) are ignored, so exports still re-import cleanly.
nonisolated struct AppSettingsImport: Decodable, Sendable {
    var primaryCategory: String?
    var secondaryCategory: String?
    var contentRightsDeclaration: String?
    var copyright: String?
    var releaseType: String?
    var earliestReleaseDate: String?
    /// Sent to `ageRatingDeclarations` as-is, so any field Apple accepts works here.
    var ageRating: [String: JSONValue]?

    var versionAttributes: [String: JSONValue] {
        var a: [String: JSONValue] = [:]
        if let copyright { a["copyright"] = .string(copyright) }
        if let releaseType { a["releaseType"] = .string(releaseType) }
        if let earliestReleaseDate { a["earliestReleaseDate"] = .string(earliestReleaseDate) }
        return a
    }

    var presentFieldNames: [String] {
        var f: [String] = []
        if primaryCategory != nil { f.append("primaryCategory") }
        if secondaryCategory != nil { f.append("secondaryCategory") }
        if contentRightsDeclaration != nil { f.append("contentRightsDeclaration") }
        f += versionAttributes.keys.sorted()
        if let ageRating, !ageRating.isEmpty { f.append("ageRating (\(ageRating.count) answers)") }
        return f
    }

    var hasAnyField: Bool { !presentFieldNames.isEmpty }

    /// These settings with a later import on top: what `newer` doesn't mention is kept.
    func merging(_ newer: AppSettingsImport) -> AppSettingsImport {
        var merged = self
        if let value = newer.primaryCategory { merged.primaryCategory = value }
        if let value = newer.secondaryCategory { merged.secondaryCategory = value }
        if let value = newer.contentRightsDeclaration { merged.contentRightsDeclaration = value }
        if let value = newer.copyright { merged.copyright = value }
        if let value = newer.releaseType {
            merged.releaseType = value
            // A date only belongs to the release type it was imported with.
            if value != "SCHEDULED" { merged.earliestReleaseDate = nil }
        }
        if let value = newer.earliestReleaseDate { merged.earliestReleaseDate = value }
        if let answers = newer.ageRating {
            merged.ageRating = (ageRating ?? [:]).merging(answers) { _, new in new }
        }
        return merged
    }

    static let categories: Set<String> = [
        "BOOKS", "BUSINESS", "DEVELOPER_TOOLS", "EDUCATION", "ENTERTAINMENT", "FINANCE",
        "FOOD_AND_DRINK", "GAMES", "GRAPHICS_AND_DESIGN", "HEALTH_AND_FITNESS", "LIFESTYLE",
        "MAGAZINES_AND_NEWSPAPERS", "MEDICAL", "MUSIC", "NAVIGATION", "NEWS", "PHOTO_AND_VIDEO",
        "PRODUCTIVITY", "REFERENCE", "SHOPPING", "SOCIAL_NETWORKING", "SPORTS", "STICKERS",
        "TRAVEL", "UTILITIES", "WEATHER",
    ]

    func validate() throws {
        for (field, value) in [("primaryCategory", primaryCategory), ("secondaryCategory", secondaryCategory)] {
            guard let value, !value.isEmpty else { continue }
            let ok = Self.categories.contains(value) || value.hasPrefix("GAMES_") || value.hasPrefix("STICKERS_")
            if !ok { throw JSONImportError.invalidValue(field: field, value: value, allowed: Self.categories.sorted().joined(separator: ", ")) }
        }
        if let v = contentRightsDeclaration, !["USES_THIRD_PARTY_CONTENT", "DOES_NOT_USE_THIRD_PARTY_CONTENT"].contains(v) {
            throw JSONImportError.invalidValue(field: "contentRightsDeclaration", value: v, allowed: "USES_THIRD_PARTY_CONTENT, DOES_NOT_USE_THIRD_PARTY_CONTENT")
        }
        if let v = releaseType, !["MANUAL", "AFTER_APPROVAL", "SCHEDULED"].contains(v) {
            throw JSONImportError.invalidValue(field: "releaseType", value: v, allowed: "MANUAL, AFTER_APPROVAL, SCHEDULED")
        }
        if releaseType == "SCHEDULED", earliestReleaseDate == nil {
            throw JSONImportError.invalidValue(field: "earliestReleaseDate", value: "(missing)", allowed: "an ISO 8601 date like 2026-12-01T09:00:00Z when releaseType is SCHEDULED")
        }
        if let copyright, copyright.count > 200 {
            throw JSONImportError.fieldTooLong(locale: "app", field: "copyright", limit: 200, actual: copyright.count)
        }
    }
}

nonisolated struct ImportBundle: Sendable {
    var localizations: [String: LocalizationImport]
    var app: AppSettingsImport?
}

private struct LocalizationBundle: Decodable {
    let localizations: [String: LocalizationImport]?
    let app: AppSettingsImport?
}

enum JSONImportError: LocalizedError {
    case invalidJSON(String)
    case missingLocalizationsKey
    case emptyLocalizations
    case fieldTooLong(locale: String, field: String, limit: Int, actual: Int)
    case invalidValue(field: String, value: String, allowed: String)

    var errorDescription: String? {
        switch self {
        case .invalidJSON(let detail):
            return "Invalid JSON: \(detail)"
        case .missingLocalizationsKey:
            return "JSON must have a top-level \"localizations\" or \"app\" key."
        case .emptyLocalizations:
            return "Nothing to import: \"localizations\" and \"app\" are both empty."
        case .invalidValue(let field, let value, let allowed):
            return "app.\(field): \"\(value)\" is not valid. Use \(allowed)."
        case .fieldTooLong(let locale, let field, let limit, let actual):
            return "\(locale): \"\(field)\" is \(actual) characters (limit \(limit))."
        }
    }
}

enum JSONImportExportService {
    static let fieldLimits: [String: Int] = [
        "name": 30,
        "subtitle": 30,
        "keywords": 100,
        "promotionalText": 170,
        "whatsNew": 4000,
        "description": 4000,
    ]

    static func parseJSON(_ string: String) throws -> ImportBundle {
        guard let data = string.data(using: .utf8) else {
            throw JSONImportError.invalidJSON("Could not read text as UTF-8.")
        }

        let bundle: LocalizationBundle
        do {
            bundle = try JSONDecoder().decode(LocalizationBundle.self, from: data)
        } catch let decodingError as DecodingError {
            switch decodingError {
            case .keyNotFound(let key, _) where key.stringValue == "localizations":
                throw JSONImportError.missingLocalizationsKey
            default:
                throw JSONImportError.invalidJSON(decodingError.localizedDescription)
            }
        }

        let localizations = bundle.localizations ?? [:]
        if bundle.localizations == nil && bundle.app == nil {
            throw JSONImportError.missingLocalizationsKey
        }
        if localizations.isEmpty && !(bundle.app?.hasAnyField ?? false) {
            throw JSONImportError.emptyLocalizations
        }
        try bundle.app?.validate()

        // Validate character limits
        for (locale, loc) in localizations {
            let fields: [(String, String?)] = [
                ("name", loc.name),
                ("subtitle", loc.subtitle),
                ("keywords", loc.keywords),
                ("whatsNew", loc.whatsNew),
                ("description", loc.description),
                ("promotionalText", loc.promotionalText),
                ("supportUrl", loc.supportUrl),
                ("marketingUrl", loc.marketingUrl),
                ("privacyPolicyUrl", loc.privacyPolicyUrl),
                ("privacyChoicesUrl", loc.privacyChoicesUrl),
            ]
            for (fieldName, value) in fields {
                if let value, let limit = fieldLimits[fieldName], value.count > limit {
                    throw JSONImportError.fieldTooLong(
                        locale: locale, field: fieldName, limit: limit, actual: value.count
                    )
                }
            }
        }

        return ImportBundle(localizations: localizations, app: bundle.app)
    }

    /// Store-listing export: name, subtitle, description and keywords for every locale, with an
    /// `app` header. Keeps the `localizations` shape so the file re-imports as-is (the decoder
    /// ignores the extra `app` key).
    static func exportMetadataJSON(
        appName: String,
        version: String?,
        platform: String,
        localizations: [LocalizationRow],
        appInfo: [AppInfoRow]
    ) -> String {
        var dict: [String: [String: String]] = [:]

        for info in appInfo {
            var entry = dict[info.locale, default: [:]]
            entry["name"] = info.name
            entry["subtitle"] = info.subtitle
            dict[info.locale] = entry
        }

        for loc in localizations {
            var entry = dict[loc.locale, default: [:]]
            entry["description"] = loc.appDescription
            entry["keywords"] = loc.keywords
            dict[loc.locale] = entry
        }

        var app: [String: Any] = ["name": appName, "platform": platform]
        if let version { app["version"] = version }

        let wrapper: [String: Any] = ["app": app, "localizations": dict]

        guard let data = try? JSONSerialization.data(
            withJSONObject: wrapper,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ) else {
            return "{}"
        }

        return String(data: data, encoding: .utf8) ?? "{}"
    }

    static func exportJSON(localizations: [LocalizationRow], appInfo: [AppInfoRow]) -> String {
        var dict: [String: [String: String]] = [:]

        // Merge appInfo data (name, subtitle)
        for info in appInfo {
            var entry = dict[info.locale, default: [:]]
            entry["name"] = info.name
            entry["subtitle"] = info.subtitle
            if !info.privacyPolicyUrl.isEmpty { entry["privacyPolicyUrl"] = info.privacyPolicyUrl }
            if !info.privacyChoicesUrl.isEmpty { entry["privacyChoicesUrl"] = info.privacyChoicesUrl }
            dict[info.locale] = entry
        }

        // Merge version localization data
        for loc in localizations {
            var entry = dict[loc.locale, default: [:]]
            entry["whatsNew"] = loc.whatsNew
            entry["description"] = loc.appDescription
            entry["keywords"] = loc.keywords
            entry["promotionalText"] = loc.promotionalText
            if !loc.supportUrl.isEmpty { entry["supportUrl"] = loc.supportUrl }
            if !loc.marketingUrl.isEmpty { entry["marketingUrl"] = loc.marketingUrl }
            dict[loc.locale] = entry
        }

        let wrapper: [String: Any] = ["localizations": dict]

        guard let data = try? JSONSerialization.data(
            withJSONObject: wrapper,
            options: [.prettyPrinted, .sortedKeys]
        ) else {
            return "{}"
        }

        return String(data: data, encoding: .utf8) ?? "{}"
    }
}
