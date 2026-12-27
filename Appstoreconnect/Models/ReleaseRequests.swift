import Foundation

/// Request bodies for building, submitting and releasing a version.
nonisolated enum ReleaseBody {
    private static func ref(_ type: String, _ id: String) -> JSONValue {
        .object(["data": .object(["type": .string(type), "id": .string(id)])])
    }

    static func attachBuild(_ buildID: String) -> RawDataBody {
        RawDataBody(data: ["type": .string("builds"), "id": .string(buildID)])
    }

    static func exportCompliance(_ buildID: String, _ usesNonExemptEncryption: Bool) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("builds"), "id": .string(buildID),
            "attributes": .object(["usesNonExemptEncryption": .bool(usesNonExemptEncryption)]),
        ])
    }

    static func createSubmission(appID: String, platform: AppPlatform) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("reviewSubmissions"),
            "attributes": .object(["platform": .string(platform.rawValue)]),
            "relationships": .object(["app": ref("apps", appID)]),
        ])
    }

    static func addItem(submissionID: String, versionID: String) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("reviewSubmissionItems"),
            "relationships": .object([
                "reviewSubmission": ref("reviewSubmissions", submissionID),
                "appStoreVersion": ref("appStoreVersions", versionID),
            ]),
        ])
    }

    /// `flag` is `submitted` or `canceled`.
    static func updateSubmission(_ id: String, _ flag: String) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("reviewSubmissions"), "id": .string(id),
            "attributes": .object([flag: .bool(true)]),
        ])
    }

    static func release(versionID: String) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("appStoreVersionReleaseRequests"),
            "relationships": .object(["appStoreVersion": ref("appStoreVersions", versionID)]),
        ])
    }

    static func createPhasedRelease(versionID: String) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("appStoreVersionPhasedReleases"),
            "attributes": .object(["phasedReleaseState": .string("INACTIVE")]),
            "relationships": .object(["appStoreVersion": ref("appStoreVersions", versionID)]),
        ])
    }

    static func setPhasedRelease(id: String, state: String) -> RawDataBody {
        RawDataBody(data: [
            "type": .string("appStoreVersionPhasedReleases"), "id": .string(id),
            "attributes": .object(["phasedReleaseState": .string(state)]),
        ])
    }
}
