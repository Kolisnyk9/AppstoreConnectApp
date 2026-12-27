import Foundation
import CryptoKit

nonisolated enum JWTService: Sendable {
    static func generateToken(keyID: String, issuerID: String, privateKeyPEM: String) throws -> String {
        let now = Date()
        let expiry = now.addingTimeInterval(20 * 60) // 20 minutes

        let header = #"{"alg":"ES256","kid":"\#(keyID)","typ":"JWT"}"#

        let payload = """
        {"iss":"\(issuerID)","iat":\(Int(now.timeIntervalSince1970)),"exp":\(Int(expiry.timeIntervalSince1970)),"aud":"appstoreconnect-v1"}
        """

        let headerB64 = base64url(Data(header.utf8))
        let payloadB64 = base64url(Data(payload.utf8))

        let signingInput = "\(headerB64).\(payloadB64)"

        let privateKey = try parseP8PrivateKey(pem: privateKeyPEM)
        let signature = try privateKey.signature(for: Data(signingInput.utf8))
        let signatureB64 = base64url(signature.rawRepresentation)

        return "\(signingInput).\(signatureB64)"
    }

    // MARK: - Private

    private static func parseP8PrivateKey(pem: String) throws -> P256.Signing.PrivateKey {
        let stripped = pem
            .replacingOccurrences(of: "-----BEGIN PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "-----END PRIVATE KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
            .trimmingCharacters(in: .whitespaces)

        guard let derData = Data(base64Encoded: stripped) else {
            throw JWTError.invalidKey
        }

        return try P256.Signing.PrivateKey(derRepresentation: derData)
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

nonisolated enum JWTError: Error, LocalizedError {
    case invalidKey

    var errorDescription: String? {
        switch self {
        case .invalidKey: return "Invalid .p8 private key format"
        }
    }
}
