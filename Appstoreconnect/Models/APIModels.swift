import Foundation

// MARK: - JSON:API Envelope

nonisolated struct JSONAPIResponse<T: Decodable>: Decodable {
    let data: T
}

nonisolated struct JSONAPIListResponse<T: Decodable>: Decodable {
    let data: [T]
}

// MARK: - App

nonisolated struct AppResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let name: String
        let bundleId: String
    }
}

/// Minimal projection used to learn which localization an app falls back to.
nonisolated struct AppPrimaryLocaleResource: Decodable, Sendable {
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let primaryLocale: String?
    }
}

// MARK: - Platform

/// The App Store platform an app record publishes on. A record can carry both (universal purchase);
/// this tool shows one at a time, iOS first.
nonisolated enum AppPlatform: String, Sendable, CaseIterable {
    case ios = "IOS"
    case macOS = "MAC_OS"

    var label: String {
        switch self {
        case .ios: return "iOS"
        case .macOS: return "macOS"
        }
    }

    /// The platforms an app has versions on, iOS first.
    static func available(in versions: [AppStoreVersionResource]) -> [AppPlatform] {
        let present = Set(versions.compactMap(\.attributes.platform))
        return allCases.filter { present.contains($0.rawValue) }
    }

    /// The platform to show, read off the app's own versions instead of assumed: `preferred` if the
    /// app has it, otherwise iOS before macOS whatever order Apple lists them in. Falls back to
    /// `.ios` for an app with no versions yet, or one on a platform this tool doesn't handle (tvOS,
    /// visionOS) — the same behaviour those apps had when the platform was hardcoded.
    static func resolve(from versions: [AppStoreVersionResource], preferring preferred: AppPlatform? = nil) -> AppPlatform {
        let available = available(in: versions)
        if let preferred, available.contains(preferred) { return preferred }
        return available.first ?? .ios
    }

    /// Only the versions of the resolved platform; everything for an app on neither iOS nor macOS.
    static func versions(_ versions: [AppStoreVersionResource], preferring preferred: AppPlatform?) -> [AppStoreVersionResource] {
        let platform = resolve(from: versions, preferring: preferred)
        let matching = versions.filter { $0.attributes.platform == platform.rawValue }
        return matching.isEmpty ? versions : matching
    }
}

// MARK: - App Store Version

nonisolated struct AppStoreVersionResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let versionString: String
        let appVersionState: String?
        let platform: String?
        /// ISO 8601; used to order versions on a timeline (the API exposes no go-live date).
        let createdDate: String?
        /// `MANUAL`, `AFTER_APPROVAL` or `SCHEDULED`.
        let releaseType: String?
        let earliestReleaseDate: String?
        let copyright: String?
    }
}

nonisolated struct AppStoreVersionCreateRequest: Encodable, Sendable {
    struct Body: Encodable, Sendable {
        struct Attributes: Encodable, Sendable {
            let platform: String
            let versionString: String
            let releaseType: String
            let earliestReleaseDate: String?
            let copyright: String?
        }
        struct Relationships: Encodable, Sendable {
            let app: ToOneRelationship
        }
        let type = "appStoreVersions"
        let attributes: Attributes
        let relationships: Relationships
    }
    let data: Body

    init(appID: String, platform: String, versionString: String, releaseType: String, earliestReleaseDate: String?, copyright: String?) {
        data = Body(
            attributes: .init(
                platform: platform,
                versionString: versionString,
                releaseType: releaseType,
                earliestReleaseDate: earliestReleaseDate,
                copyright: copyright
            ),
            relationships: .init(app: .init(data: .init(type: "apps", id: appID)))
        )
    }
}

// MARK: - App Store Version Localization

nonisolated struct AppStoreVersionLocalizationResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let locale: String
        let whatsNew: String?
        let description: String?
        let keywords: String?
        let promotionalText: String?
        let supportUrl: String?
        let marketingUrl: String?
    }
}

// MARK: - App Info

nonisolated struct AppInfoResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let appStoreState: String?
    }
}

// MARK: - App Info Localization

nonisolated struct AppInfoLocalizationResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let locale: String
        let name: String?
        let subtitle: String?
        let privacyPolicyUrl: String?
        let privacyChoicesUrl: String?
    }
}

// MARK: - App Screenshot Set

nonisolated struct AppScreenshotSetResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes
    let relationships: Relationships?

    nonisolated struct Attributes: Decodable, Sendable {
        let screenshotDisplayType: String?
    }

    nonisolated struct Relationships: Decodable, Sendable {
        let appScreenshots: AppScreenshotsRel?

        nonisolated struct AppScreenshotsRel: Decodable, Sendable {
            let data: [RelationshipID]?
        }
    }
}

nonisolated struct RelationshipID: Decodable, Sendable {
    let type: String
    let id: String
}

// MARK: - App Screenshot

nonisolated struct AppScreenshotResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let fileSize: Int?
        let fileName: String?
        let sourceFileChecksum: String?
        let imageAsset: ImageAsset?
        let assetDeliveryState: AssetDeliveryState?
        let uploadOperations: [UploadOperation]?
        let uploaded: Bool?
    }

    nonisolated struct ImageAsset: Decodable, Sendable {
        let templateUrl: String?
        let height: Int?
        let width: Int?
    }

    nonisolated struct AssetDeliveryState: Decodable, Sendable {
        let state: String?
        let errors: [AssetDeliveryError]?

        nonisolated struct AssetDeliveryError: Decodable, Sendable {
            let code: String?
            let description: String?
        }
    }

    nonisolated struct UploadOperation: Decodable, Sendable {
        let method: String?
        let url: String?
        let length: Int?
        let offset: Int?
        let requestHeaders: [RequestHeader]?
    }

    nonisolated struct RequestHeader: Decodable, Sendable {
        let name: String?
        let value: String?
    }
}

nonisolated struct AppScreenshotSetsListResponse: Decodable, Sendable {
    let data: [AppScreenshotSetResource]
    let included: [AppScreenshotResource]?
}

// MARK: - Customer Reviews

nonisolated struct CustomerReviewResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes
    let relationships: Relationships?

    nonisolated struct Attributes: Decodable, Sendable {
        let rating: Int?
        let title: String?
        let body: String?
        let reviewerNickname: String?
        let createdDate: String?
        let territory: String?
    }

    nonisolated struct Relationships: Decodable, Sendable {
        let response: ResponseRel?

        nonisolated struct ResponseRel: Decodable, Sendable {
            let data: RelationshipID?
        }
    }
}

nonisolated struct CustomerReviewResponseResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let responseBody: String?
        let lastModifiedDate: String?
        let state: String?
    }
}

/// Reviews list page: `data` reviews plus `included` developer responses and a cursor in `links.next`.
nonisolated struct CustomerReviewsPageResponse: Decodable, Sendable {
    let data: [CustomerReviewResource]
    let included: [CustomerReviewResponseResource]?
    let links: PageLinks?
}

nonisolated struct PageLinks: Decodable, Sendable {
    let next: String?
}

/// Body for POST /v1/customerReviewResponses — publishes (or replaces) the developer's reply
/// to a customer review.
nonisolated struct CustomerReviewResponseCreateRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let responseBody: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let review: Relationship

            nonisolated struct Relationship: Encodable, Sendable {
                let data: RelationshipData

                nonisolated struct RelationshipData: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(reviewID: String, responseBody: String) {
        self.data = CreateData(
            type: "customerReviewResponses",
            attributes: .init(responseBody: responseBody),
            relationships: .init(
                review: .init(data: .init(type: "customerReviews", id: reviewID))
            )
        )
    }
}

// MARK: - Apple Error Response

nonisolated struct JSONAPIErrorResponse: Decodable, Sendable {
    let errors: [APIErrorDetail]

    nonisolated struct APIErrorDetail: Decodable, Sendable {
        let id: String?
        let status: String?
        let code: String?
        let title: String?
        let detail: String?
        let source: Source?

        nonisolated struct Source: Decodable, Sendable {
            let pointer: String?
        }
    }
}

// MARK: - iTunes Lookup (for app icons)

nonisolated struct ITunesLookupResponse: Decodable, Sendable {
    let results: [ITunesAppResult]
}

nonisolated struct ITunesAppResult: Decodable, Sendable {
    let trackId: Int?
    let trackName: String?
    let artworkUrl100: String?
    let averageUserRating: Double?
    let userRatingCount: Int?
    /// Apple's genre ids for the app, primary first. Stable across storefronts.
    let genreIds: [String]?
    /// The same categories, named in the language of the storefront that was queried.
    let genres: [String]?
}

// MARK: - Raw JSON:API bodies (app-level settings import)

extension JSONValue: Encodable {
    nonisolated func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
}

/// `{"data": {...}}` built from loose values, for endpoints whose bodies vary by field set.
nonisolated struct RawDataBody: Encodable, Sendable {
    let data: [String: JSONValue]
}

/// `{"data": {"type": ..., "id": ...}}` or `{"data": null}` — the shape of a to-one relationship.
nonisolated struct OptionalIDResponse: Decodable, Sendable {
    let data: RelationshipID?
}

// MARK: - Flexible PATCH Request Body

nonisolated struct FlexiblePatchRequest: Encodable, Sendable {
    let data: PatchData

    nonisolated struct PatchData: Encodable, Sendable {
        let type: String
        let id: String
        /// A nil value is sent as `null`, which clears the field.
        let attributes: [String: String?]
    }

    init(type: String, id: String, attributes: [String: String?]) {
        self.data = PatchData(type: type, id: id, attributes: attributes)
    }
}

// MARK: - POST Request Bodies

nonisolated struct VersionLocalizationCreateRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let locale: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appStoreVersion: Relationship

            nonisolated struct Relationship: Encodable, Sendable {
                let data: RelationshipData

                nonisolated struct RelationshipData: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(versionID: String, locale: String) {
        self.data = CreateData(
            type: "appStoreVersionLocalizations",
            attributes: .init(locale: locale),
            relationships: .init(
                appStoreVersion: .init(
                    data: .init(type: "appStoreVersions", id: versionID)
                )
            )
        )
    }
}

nonisolated struct AppInfoLocalizationCreateRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let locale: String
            let name: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appInfo: Relationship

            nonisolated struct Relationship: Encodable, Sendable {
                let data: RelationshipData

                nonisolated struct RelationshipData: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(appInfoID: String, locale: String, name: String) {
        self.data = CreateData(
            type: "appInfoLocalizations",
            attributes: .init(locale: locale, name: name),
            relationships: .init(
                appInfo: .init(
                    data: .init(type: "appInfos", id: appInfoID)
                )
            )
        )
    }
}

// MARK: - Screenshot Request Bodies

nonisolated struct AppScreenshotSetCreateRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let screenshotDisplayType: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appStoreVersionLocalization: Rel

            nonisolated struct Rel: Encodable, Sendable {
                let data: RelID

                nonisolated struct RelID: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(versionLocalizationID: String, displayType: String) {
        self.data = CreateData(
            type: "appScreenshotSets",
            attributes: .init(screenshotDisplayType: displayType),
            relationships: .init(
                appStoreVersionLocalization: .init(
                    data: .init(type: "appStoreVersionLocalizations", id: versionLocalizationID)
                )
            )
        )
    }
}

nonisolated struct AppScreenshotReservationRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let fileSize: Int
            let fileName: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appScreenshotSet: Rel

            nonisolated struct Rel: Encodable, Sendable {
                let data: RelID

                nonisolated struct RelID: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(screenshotSetID: String, fileName: String, fileSize: Int) {
        self.data = CreateData(
            type: "appScreenshots",
            attributes: .init(fileSize: fileSize, fileName: fileName),
            relationships: .init(
                appScreenshotSet: .init(
                    data: .init(type: "appScreenshotSets", id: screenshotSetID)
                )
            )
        )
    }
}

nonisolated struct AppScreenshotCommitRequest: Encodable, Sendable {
    let data: CommitData

    nonisolated struct CommitData: Encodable, Sendable {
        let type: String
        let id: String
        let attributes: Attributes

        nonisolated struct Attributes: Encodable, Sendable {
            let uploaded: Bool
            let sourceFileChecksum: String
        }
    }

    init(screenshotID: String, checksum: String) {
        self.data = CommitData(
            type: "appScreenshots",
            id: screenshotID,
            attributes: .init(uploaded: true, sourceFileChecksum: checksum)
        )
    }
}

nonisolated struct AppScreenshotReorderRequest: Encodable, Sendable {
    let data: [RelID]

    nonisolated struct RelID: Encodable, Sendable {
        let type: String
        let id: String
    }

    init(screenshotIDs: [String]) {
        self.data = screenshotIDs.map { RelID(type: "appScreenshots", id: $0) }
    }
}

// MARK: - App Preview Set

nonisolated struct AppPreviewSetResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes
    let relationships: Relationships?

    nonisolated struct Attributes: Decodable, Sendable {
        let previewType: String?
    }

    nonisolated struct Relationships: Decodable, Sendable {
        let appPreviews: AppPreviewsRel?

        nonisolated struct AppPreviewsRel: Decodable, Sendable {
            let data: [RelationshipID]?
        }
    }
}

// MARK: - App Preview

/// A video preview. Upload mechanics (reservation → chunk PUTs → commit) are identical to screenshots, so
/// the upload operation and delivery-state shapes are shared with `AppScreenshotResource`.
nonisolated struct AppPreviewResource: Decodable, Sendable, Identifiable {
    let type: String
    let id: String
    let attributes: Attributes

    nonisolated struct Attributes: Decodable, Sendable {
        let fileSize: Int?
        let fileName: String?
        let sourceFileChecksum: String?
        let previewFrameTimeCode: String?
        let mimeType: String?
        let videoUrl: String?
        let previewImage: AppScreenshotResource.ImageAsset?
        let assetDeliveryState: AppScreenshotResource.AssetDeliveryState?
        /// Transcoding state. Lags `assetDeliveryState`: the bytes can be COMPLETE while the video is still processing.
        let videoDeliveryState: AppScreenshotResource.AssetDeliveryState?
        let uploadOperations: [AppScreenshotResource.UploadOperation]?
        let uploaded: Bool?
    }
}

nonisolated struct AppPreviewSetsListResponse: Decodable, Sendable {
    let data: [AppPreviewSetResource]
    let included: [AppPreviewResource]?
}

// MARK: - App Preview Request Bodies

nonisolated struct AppPreviewSetCreateRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let previewType: String
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appStoreVersionLocalization: Rel

            nonisolated struct Rel: Encodable, Sendable {
                let data: RelID

                nonisolated struct RelID: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(versionLocalizationID: String, previewType: String) {
        self.data = CreateData(
            type: "appPreviewSets",
            attributes: .init(previewType: previewType),
            relationships: .init(
                appStoreVersionLocalization: .init(
                    data: .init(type: "appStoreVersionLocalizations", id: versionLocalizationID)
                )
            )
        )
    }
}

nonisolated struct AppPreviewReservationRequest: Encodable, Sendable {
    let data: CreateData

    nonisolated struct CreateData: Encodable, Sendable {
        let type: String
        let attributes: Attributes
        let relationships: Relationships

        nonisolated struct Attributes: Encodable, Sendable {
            let fileSize: Int
            let fileName: String
            let mimeType: String?
        }

        nonisolated struct Relationships: Encodable, Sendable {
            let appPreviewSet: Rel

            nonisolated struct Rel: Encodable, Sendable {
                let data: RelID

                nonisolated struct RelID: Encodable, Sendable {
                    let type: String
                    let id: String
                }
            }
        }
    }

    init(previewSetID: String, fileName: String, fileSize: Int, mimeType: String?) {
        self.data = CreateData(
            type: "appPreviews",
            attributes: .init(fileSize: fileSize, fileName: fileName, mimeType: mimeType),
            relationships: .init(
                appPreviewSet: .init(
                    data: .init(type: "appPreviewSets", id: previewSetID)
                )
            )
        )
    }
}

nonisolated struct AppPreviewCommitRequest: Encodable, Sendable {
    let data: CommitData

    nonisolated struct CommitData: Encodable, Sendable {
        let type: String
        let id: String
        let attributes: Attributes

        nonisolated struct Attributes: Encodable, Sendable {
            let uploaded: Bool
            let sourceFileChecksum: String
        }
    }

    init(previewID: String, checksum: String) {
        self.data = CommitData(
            type: "appPreviews",
            id: previewID,
            attributes: .init(uploaded: true, sourceFileChecksum: checksum)
        )
    }
}

nonisolated struct AppPreviewReorderRequest: Encodable, Sendable {
    let data: [RelID]

    nonisolated struct RelID: Encodable, Sendable {
        let type: String
        let id: String
    }

    init(previewIDs: [String]) {
        self.data = previewIDs.map { RelID(type: "appPreviews", id: $0) }
    }
}
