import Foundation

// Pre-submission check. Pure logic over what App Store Connect returned, so it can be tested without
// a network. A blocker is something Apple's help pages list as required, or a state App Store Connect
// refuses; everything that's only advisable is a warning.

// MARK: - Version states

nonisolated enum VersionState {
    /// The version's own content and build can still be changed.
    static let editable: Set<String> = [
        "PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY",
    ]
    /// States this app submits from. Rejected versions sit in a submission with unresolved issues,
    /// which has to be answered in App Store Connect, so they're deliberately left out.
    static let submittable: Set<String> = [
        "PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW", "DEVELOPER_REJECTED", "INVALID_BINARY",
    ]
    static let rejected: Set<String> = ["REJECTED", "METADATA_REJECTED"]
    static let published: Set<String> = [
        "READY_FOR_DISTRIBUTION", "REPLACED_WITH_NEW_VERSION", "DEVELOPER_REMOVED_FROM_SALE",
    ]
    static let inReview: Set<String> = ["WAITING_FOR_REVIEW", "IN_REVIEW"]
}

// MARK: - Build

nonisolated struct ReleaseBuild: Sendable, Identifiable, Hashable {
    let id: String
    /// The build number. The marketing version lives on Apple's separate preReleaseVersion resource.
    let number: String
    let uploadedDate: Date?
    let processingState: String
    let expired: Bool
    /// Nil until someone answers the export compliance question for this build.
    let usesNonExemptEncryption: Bool?
    let internalOnly: Bool

    var isSelectable: Bool { processingState == "VALID" && !expired && !internalOnly }

    init(_ resource: LooseResource) {
        id = resource.id
        number = resource.attr("version")?.string ?? "?"
        uploadedDate = resource.attr("uploadedDate")?.string.flatMap(ReleaseDate.parse)
        processingState = resource.attr("processingState")?.string ?? "UNKNOWN"
        expired = resource.attr("expired") == .bool(true)
        if case .bool(let value)? = resource.attr("usesNonExemptEncryption") {
            usesNonExemptEncryption = value
        } else {
            usesNonExemptEncryption = nil
        }
        internalOnly = resource.attr("buildAudienceType")?.string == "INTERNAL_ONLY"
    }
}

nonisolated enum ReleaseDate {
    static func parse(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: string) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string)
    }
}

// MARK: - Issues

nonisolated struct ReadinessIssue: Identifiable, Sendable, Equatable {
    enum Severity: Sendable { case blocker, warning }
    /// Where the user goes to fix it.
    enum Destination: Sendable { case text, screenshots, previews, release, appStoreConnect }

    let severity: Severity
    let title: String
    var detail: String?
    /// Affected languages; empty when the problem belongs to the version or app as a whole.
    var locales: [String] = []
    let destination: Destination

    var id: String { title }
}

/// Screenshot and preview state for one language.
nonisolated struct LocaleMedia: Sendable {
    /// Uploaded screenshots per display type (`APP_IPHONE_67`…).
    var screenshotCounts: [String: Int] = [:]
    var failedScreenshots = 0
    var pendingScreenshots = 0
    var failedPreviews = 0
    var pendingPreviews = 0
    var legacyScreenshots = 0

    var totalScreenshots: Int { screenshotCounts.values.reduce(0, +) }
}

/// Everything the check looks at, as saved in App Store Connect.
nonisolated struct ReleaseSnapshot: Sendable {
    var platform: AppPlatform
    var primaryLocale: String?
    /// False for an app's very first version, which has no What's New.
    var isUpdate: Bool
    var copyright: String?
    var build: ReleaseBuild?
    var versionLocalizations: [AppStoreVersionLocalizationResource]
    var infoLocalizations: [AppInfoLocalizationResource]
    var hasPrimaryCategory: Bool
    var contentRights: String?
    /// App Review contact details; nil when none were ever entered.
    var reviewDetail: LooseResource?
    var media: [String: LocaleMedia]
    /// Languages whose screenshots or previews couldn't be read.
    var unreadableMedia: [String] = []
    /// Links that answered with an error, with a short reason.
    var brokenLinks: [String: String] = [:]
}

// MARK: - Check

nonisolated enum ReleaseCheck {
    static func issues(for s: ReleaseSnapshot) -> [ReadinessIssue] {
        let all = buildIssues(s) + textIssues(s) + mediaIssues(s) + linkIssues(s) + appIssues(s)
        return all.filter { $0.severity == .blocker } + all.filter { $0.severity == .warning }
    }

    private static func isBlank(_ value: String?) -> Bool {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static func buildIssues(_ s: ReleaseSnapshot) -> [ReadinessIssue] {
        guard let build = s.build else {
            return [.init(severity: .blocker, title: "No build attached", detail: "Pick a build in the Build card.", destination: .release)]
        }
        var issues: [ReadinessIssue] = []
        if build.expired {
            issues.append(.init(severity: .blocker, title: "The attached build has expired", detail: "Build \(build.number) can't be submitted. Attach a newer one.", destination: .release))
        }
        if build.processingState != "VALID" {
            issues.append(.init(severity: .blocker, title: "The attached build isn't ready", detail: "Build \(build.number) is \(build.processingState.lowercased()).", destination: .release))
        }
        if build.usesNonExemptEncryption == nil {
            issues.append(.init(severity: .blocker, title: "Export compliance isn't answered", detail: "Answer the encryption question for build \(build.number) in the Build card.", destination: .release))
        }
        return issues
    }

    private static func textIssues(_ s: ReleaseSnapshot) -> [ReadinessIssue] {
        var issues: [ReadinessIssue] = []
        let locs = s.versionLocalizations.sorted { $0.attributes.locale < $1.attributes.locale }
        let infos = s.infoLocalizations.sorted { $0.attributes.locale < $1.attributes.locale }

        func add(_ severity: ReadinessIssue.Severity, _ title: String, _ detail: String? = nil, in locales: [String]) {
            guard !locales.isEmpty else { return }
            issues.append(.init(severity: severity, title: title, detail: detail, locales: locales, destination: .text))
        }
        func missing(_ value: (AppStoreVersionLocalizationResource.Attributes) -> String?) -> [String] {
            locs.filter { isBlank(value($0.attributes)) }.map(\.attributes.locale)
        }
        func over(_ limit: Int, _ value: (AppStoreVersionLocalizationResource.Attributes) -> String?) -> [String] {
            locs.filter { (value($0.attributes) ?? "").count > limit }.map(\.attributes.locale)
        }

        if locs.isEmpty {
            issues.append(.init(severity: .blocker, title: "The version has no languages", destination: .text))
        }
        if s.isUpdate { add(.blocker, "What's New is empty", in: missing(\.whatsNew)) }
        add(.blocker, "Description is empty", in: missing(\.description))
        add(.blocker, "Keywords are empty", in: missing(\.keywords))
        add(.blocker, "Support URL is empty", in: missing(\.supportUrl))

        add(.blocker, "What's New is too long", "The limit is 4000 characters.", in: over(4000, \.whatsNew))
        add(.blocker, "Description is too long", "The limit is 4000 characters.", in: over(4000, \.description))
        add(.blocker, "Keywords are too long", "The limit is 100 characters.", in: over(100, \.keywords))
        add(.blocker, "Promotional text is too long", "The limit is 170 characters.", in: over(170, \.promotionalText))

        add(.blocker, "App name is empty", in: infos.filter { isBlank($0.attributes.name) }.map(\.attributes.locale))
        add(.blocker, "App name is too long", "The limit is 30 characters.", in: infos.filter { ($0.attributes.name ?? "").count > 30 }.map(\.attributes.locale))
        add(.blocker, "Subtitle is too long", "The limit is 30 characters.", in: infos.filter { ($0.attributes.subtitle ?? "").count > 30 }.map(\.attributes.locale))

        // The policy is required once; other languages fall back to the primary one.
        let policies = infos.filter { !isBlank($0.attributes.privacyPolicyUrl) }.map(\.attributes.locale)
        if !infos.isEmpty, policies.isEmpty {
            issues.append(.init(severity: .blocker, title: "Privacy Policy URL is missing", destination: .text))
        } else {
            add(.warning, "Privacy Policy URL is missing in some languages", in: infos.map(\.attributes.locale).filter { !policies.contains($0) })
        }
        add(.warning, "Subtitle is empty", in: infos.filter { isBlank($0.attributes.subtitle) }.map(\.attributes.locale))
        return issues
    }

    private static func mediaIssues(_ s: ReleaseSnapshot) -> [ReadinessIssue] {
        var issues: [ReadinessIssue] = []
        let locales = s.media.keys.sorted()

        func add(_ severity: ReadinessIssue.Severity, _ title: String, _ detail: String, _ destination: ReadinessIssue.Destination, where match: (LocaleMedia) -> Bool) {
            let affected = locales.filter { s.media[$0].map(match) ?? false }
            guard !affected.isEmpty else { return }
            issues.append(.init(severity: severity, title: title, detail: detail, locales: affected, destination: destination))
        }

        if let primary = s.primaryLocale, let media = s.media[primary] {
            if media.totalScreenshots == 0 {
                issues.append(.init(severity: .blocker, title: "The primary language has no screenshots", detail: "Apple requires at least one.", locales: [primary], destination: .screenshots))
            } else if s.platform == .ios {
                if !media.screenshotCounts.contains(where: { $0.key.hasPrefix("APP_IPHONE") && $0.value > 0 }) {
                    issues.append(.init(severity: .warning, title: "No iPhone screenshots", detail: "Required if the app runs on iPhone.", locales: [primary], destination: .screenshots))
                }
                if (media.screenshotCounts[ScreenshotDisplayType.ipadPro129.rawValue] ?? 0) == 0 {
                    issues.append(.init(severity: .warning, title: "No iPad 13\" screenshots", detail: "Required if the app supports iPad.", locales: [primary], destination: .screenshots))
                }
            }
            let empty = locales.filter { $0 != primary && s.media[$0]?.totalScreenshots == 0 }
            if !empty.isEmpty {
                issues.append(.init(severity: .warning, title: "Languages without their own screenshots", detail: "They show another language's screenshots.", locales: empty, destination: .screenshots))
            }
        } else if !s.media.isEmpty, s.media.values.allSatisfy({ $0.totalScreenshots == 0 }) {
            issues.append(.init(severity: .blocker, title: "There are no screenshots", detail: "Apple requires at least one.", destination: .screenshots))
        }

        add(.blocker, "Apple rejected some screenshots", "Re-upload them with Fix Problems.", .screenshots) { $0.failedScreenshots > 0 }
        add(.blocker, "Screenshots are still processing", "Wait until Apple finishes, then check again.", .screenshots) { $0.pendingScreenshots > 0 }
        add(.blocker, "Apple rejected some app previews", "Replace the failed videos.", .previews) { $0.failedPreviews > 0 }
        add(.blocker, "App previews are still processing", "Wait until Apple finishes, then check again.", .previews) { $0.pendingPreviews > 0 }
        add(.warning, "Screenshots in legacy slots", "Leftovers there can be refused for wrong dimensions. Use Delete Legacy.", .screenshots) { $0.legacyScreenshots > 0 }

        if !s.unreadableMedia.isEmpty {
            issues.append(.init(severity: .warning, title: "Couldn't check screenshots and previews", detail: "App Store Connect didn't answer for these languages. Run the check again.", locales: s.unreadableMedia.sorted(), destination: .screenshots))
        }
        return issues
    }

    /// Every distinct http(s) link in the metadata, with the languages using it.
    static func links(in s: ReleaseSnapshot) -> [String: [String]] {
        var links: [String: Set<String>] = [:]
        func add(_ value: String?, _ locale: String) {
            guard let link = value?.trimmingCharacters(in: .whitespacesAndNewlines), isValidLink(link) else { return }
            links[link, default: []].insert(locale)
        }
        for loc in s.versionLocalizations {
            add(loc.attributes.supportUrl, loc.attributes.locale)
            add(loc.attributes.marketingUrl, loc.attributes.locale)
        }
        for info in s.infoLocalizations {
            add(info.attributes.privacyPolicyUrl, info.attributes.locale)
            add(info.attributes.privacyChoicesUrl, info.attributes.locale)
        }
        return links.mapValues { $0.sorted() }
    }

    static func isValidLink(_ link: String) -> Bool {
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased() else { return false }
        return ["http", "https"].contains(scheme) && !(url.host() ?? "").isEmpty
    }

    private static func linkIssues(_ s: ReleaseSnapshot) -> [ReadinessIssue] {
        var malformed: Set<String> = []
        for loc in s.versionLocalizations {
            for link in [loc.attributes.supportUrl, loc.attributes.marketingUrl] where !isBlank(link) && !isValidLink(link!.trimmingCharacters(in: .whitespacesAndNewlines)) {
                malformed.insert(loc.attributes.locale)
            }
        }
        for info in s.infoLocalizations {
            for link in [info.attributes.privacyPolicyUrl, info.attributes.privacyChoicesUrl] where !isBlank(link) && !isValidLink(link!.trimmingCharacters(in: .whitespacesAndNewlines)) {
                malformed.insert(info.attributes.locale)
            }
        }
        var issues: [ReadinessIssue] = []
        if !malformed.isEmpty {
            issues.append(.init(severity: .blocker, title: "Some links aren't valid URLs", detail: "Include the full address, starting with https://.", locales: malformed.sorted(), destination: .text))
        }
        let used = links(in: s)
        for (link, reason) in s.brokenLinks.sorted(by: { $0.key < $1.key }) {
            issues.append(.init(severity: .warning, title: "Link doesn't open: \(link)", detail: reason, locales: used[link] ?? [], destination: .text))
        }
        return issues
    }

    private static func appIssues(_ s: ReleaseSnapshot) -> [ReadinessIssue] {
        var issues: [ReadinessIssue] = []
        func block(_ title: String, _ detail: String? = nil) {
            issues.append(.init(severity: .blocker, title: title, detail: detail, destination: .appStoreConnect))
        }
        if isBlank(s.copyright) { block("Copyright is empty") }
        if !s.hasPrimaryCategory { block("No primary category") }
        if isBlank(s.contentRights) { block("Content rights aren't declared") }

        let contact = ["contactFirstName", "contactLastName", "contactPhone", "contactEmail"]
        if contact.contains(where: { isBlank(s.reviewDetail?.attr($0)?.string) }) {
            block("App Review contact is incomplete", "Apple needs a name, phone and email.")
        }
        if s.reviewDetail?.attr("demoAccountRequired") == .bool(true), isBlank(s.reviewDetail?.attr("demoAccountName")?.string) {
            block("Demo account is missing", "Sign-in is marked as required, but there's no account for the reviewer.")
        }
        return issues
    }
}

// MARK: - Apple's error list

nonisolated enum APIErrorMessages {
    /// Every reason in an App Store Connect error, including the per-item ones Apple nests under
    /// `meta.associatedErrors` when a version isn't ready to be submitted.
    static func from(_ error: Error) -> [String] {
        guard case let APIError.httpError(status, body) = error else { return [error.localizedDescription] }
        var messages: [String] = []
        func collect(_ value: JSONValue?) {
            switch value {
            case .array(let items): items.forEach(collect)
            case .object(let dict):
                let associated = dict["meta"]?["associatedErrors"]
                if let associated {
                    if case .object(let groups) = associated {
                        for key in groups.keys.sorted() { collect(groups[key]) }
                    } else {
                        collect(associated)
                    }
                }
                if let text = dict["detail"]?.string ?? dict["title"]?.string, !messages.contains(text) {
                    // The outer message only introduces the nested ones.
                    if associated != nil { messages.insert(text, at: 0) } else { messages.append(text) }
                }
            default: break
            }
        }
        if let json = try? JSONDecoder().decode(JSONValue.self, from: Data(body.utf8)) { collect(json["errors"]) }
        if status == 403 {
            messages.append("The API key needs the Admin or App Manager role to submit and release.")
        }
        return messages.isEmpty ? ["App Store Connect answered with HTTP \(status)."] : messages
    }
}
